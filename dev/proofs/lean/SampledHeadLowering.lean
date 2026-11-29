-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import BranchSampling
import CausalChunk
import MaskedHeadLowering

namespace Kontinuum.SampledHead
open MaskedHead BranchSampling

/-- One declared integer sampling policy. Decode every score word to its
    level, then look up mass by distance below the maximum eligible level
    of this row. A distance outside the table has zero mass. -/
structure TablePolicy where
  key : Nat
  level : Word → Nat
  masses : List Nat

/-- One proposed representation of the table, unsigned 16-bit little endian.
    The index is a score-level distance. The base is a byte address. -/
structure PackedTable where
  base : Nat
  entries : Nat
  extent : Nat
  byteAt : Nat → Fin 256

def PackedTable.read (t : PackedTable) (distance : Nat) : Nat :=
  let a := t.base+2*distance
  if distance < t.entries ∧ a+1 < t.extent then
    (t.byteAt a).val + 256*(t.byteAt (a+1)).val else 0

structure LoadedTable (t : PackedTable) (declared : List Nat) : Prop where
  count : t.entries = declared.length
  fits : t.base+2*t.entries ≤ t.extent
  bytes : ∀ i m, declared[i]? = some m →
    (t.byteAt (t.base+2*i)).val = m%256 ∧ (t.byteAt (t.base+2*i+1)).val = m/256

theorem read_table (t : PackedTable) (declared : List Nat) (loaded : LoadedTable t declared)
    (d : Nat) : t.read d = declared[d]?.getD 0 := by
  by_cases inside : d < declared.length
  · have valid : d < t.entries ∧ t.base+2*d+1 < t.extent := by
      have := loaded.fits
      have := loaded.count
      omega
    have cell := loaded.bytes d declared[d] (List.getElem?_eq_getElem inside)
    simp only [PackedTable.read,ite_eq_left valid,List.getElem?_eq_getElem inside,Option.getD_some,cell.1,cell.2]
    exact Nat.mod_add_div _ _
  · simp [PackedTable.read,loaded.count,inside]

/-- A normalized codec for every representable table, independent of the
    checkpoint and of the address at which the plugin places it. -/
def littleEndian (base : Nat) (ms : List (Fin 65536)) : PackedTable where
  base := base
  entries := ms.length
  extent := base+2*ms.length
  byteAt a :=
    let offset := a-base
    let m := (ms[offset/2]?.getD 0).val
    Fin.ofNat 256 (if offset%2 = 0 then m else m/256)

theorem little_endian_qualifies (base : Nat) (ms : List (Fin 65536)) :
    LoadedTable (littleEndian base ms) (ms.map Fin.val) := by
  refine ⟨by simp [littleEndian],Nat.le_refl _,?_⟩
  intro i m slot
  simp only [List.getElem?_map] at slot
  cases hi : ms[i]? with
  | none => simp [hi] at slot
  | some v =>
    obtain rfl : v.val = m := by simpa [hi] using slot
    have high : v.val/256 < 256 := by have := v.isLt; omega
    simp [littleEndian,show base+2*i+1-base = 2*i+1 by omega,
      show (2*i+1)/2 = i by omega,show (2*i+1)%2 = 1 by omega,hi,Nat.mod_eq_of_lt high]

def legalGather {h} (p : Profile h) (policy maskPort : Nat) : Bool :=
  privateConsumer p.graph p.binding.graph (.maskedMass policy) [maskPort] &&
  decide (p.graph.head.reads = some [p.hiddenPort] ∧ p.graph.pick.id = p.tokenPort ∧
    maskPort ≠ p.hiddenPort ∧ maskPort ≠ p.graph.head.id ∧
    0 < h ∧ 0 < p.rows ∧ p.source.columns.Perm (List.range h) ∧ p.sparse = p.source)

def onlyProjectionReadsHidden {h} (p : Profile h) : Bool :=
  !p.graph.outputs.contains p.hiddenPort &&
  scanUses p.hiddenPort p.graph.head.id p.graph.inputs p.graph.nodes

def HiddenPrivate {h} (p : Profile h) : Prop :=
  p.hiddenPort ∉ p.graph.outputs ∧ ∀ n ∈ p.graph.nodes, n.id ≠ p.graph.head.id →
    ∃ reads, n.reads = some reads ∧ p.hiddenPort ∉ reads

theorem hidden_scan {h} (p : Profile h) (ok : onlyProjectionReadsHidden p = true) : HiddenPrivate p := by
  obtain ⟨outs,uses⟩ := Bool.and_eq_true_iff.mp ok
  exact ⟨by simpa using outs,scan_excludes_observers _ _ _ _ uses⟩

private def leId (a b : Nat) := decide (a ≤ b)

/-- Worker completion and lane order may be arbitrary. The seeded inverse
    CDF observes the canonical ID order even when two images have equal mass. -/
theorem canonical_ids {xs : List Nat} {v : Nat} {allow : Nat → Bool}
    (cover : xs.Perm ((List.range v).filter allow)) :
    xs.mergeSort leId = (List.range v).filter allow := by
  apply List.Perm.eq_of_pairwise (le := (· ≤ ·))
  · exact fun _ _ _ _ => Nat.le_antisymm
  · have h := List.pairwise_mergeSort (le := leId)
      (by simp [leId]; exact fun _ _ _ => Nat.le_trans)
      (by simp [leId]; exact Nat.le_total) xs
    simpa [leId] using h
  · exact List.pairwise_le_range.filter allow
  · exact (List.mergeSort_perm xs leId).trans cover

def partition {α} : List Nat → List α → List (List α)
  | [],xs => [xs]
  | w::ws,xs => xs.take w :: partition ws (xs.drop w)

theorem partition_covers {α} (widths : List Nat) (xs : List α) :
    (partition widths xs).flatten = xs := by
  induction widths generalizing xs with
  | nil => simp [partition]
  | cons w ws ih => simp [partition,ih]

abbrev Level := Nat × Nat
def peak : List Level → Nat
  | [] => 0
  | x::xs => max x.2 (peak xs)
def rowPeak : List (List Level) → Nat
  | [] => 0
  | xs::rest => max (peak xs) (rowPeak rest)

private theorem peak_append (xs ys : List Level) : peak (xs++ys) = max (peak xs) (peak ys) := by
  induction xs with
  | nil => simp [peak]
  | cons x xs ih => simp [peak,ih,Nat.max_assoc]

theorem shared_row_peak (parts : List (List Level)) : rowPeak parts = peak parts.flatten := by
  induction parts with
  | nil => rfl
  | cons xs more ih => simp [rowPeak,peak_append,ih]

def bin (table : List Nat) (rowMax : Nat) (x : Level) : Bin :=
  (x.1,table[rowMax-x.2]?.getD 0)

/-- The source applies the mask to the dense projection before taking its
    row maximum. IDs are canonical and all vocabulary scores are available. -/
def dense {h} (p : Profile h) (r : Row h) (pol : TablePolicy) (allow : Nat → Bool) :=
  let scores := (List.range p.rows).map (fun t => (t,pol.level (logicalWord p r t)))
  let valid := scores.filter (fun x => allow x.1)
  valid.map (bin pol.masses (peak valid))

def sparse {h} (p : Profile h) (r : Row h) (decode : Word → Nat) (lut : PackedTable) (ids widths : List Nat) :=
  let scores := (ids.mergeSort leId).map (fun t => (t,decode (physicalWord p r t)))
  let parts := partition widths scores
  let top := rowPeak parts
  parts.map (List.map (fun x => (x.1,lut.read (top-x.2))))

private theorem mask_scores (ids : List Nat) (score : Nat → Nat) (allow : Nat → Bool) :
    (ids.map (fun t => (t,score t))).filter (fun x => allow x.1) =
      (ids.filter allow).map (fun t => (t,score t)) := by
  induction ids with
  | nil => rfl
  | cons t ts ih => cases test : allow t <;> simp [test,ih]

/-- From an authenticated mask return and loaded weight image to the same
    ordered masses as the dense source. The mask SSA operand is part of
    the worker receipt. The qualifier binds the declared table and decoder. -/
theorem from_projection {h} (p : Profile h) (r : Row h) (pol : TablePolicy) (maskPort : Nat)
    (decode : Word → Nat) (lut : PackedTable) (loadedTable : LoadedTable lut pol.masses)
    (levels : ∀ t, t < p.rows → decode (logicalWord p r t) = pol.level (logicalWord p r t))
    (f : MaskReceipt (Nat × Nat)) (ids widths : List Nat)
    (ok : legalGather p pol.key maskPort = true)
    (bound : r.binding = p.binding)
    (collected : collect p (r.owner,maskPort) f = some ids)
    (image : ∀ a, a < p.rows*h → r.physical a = pack h r.logical a) :
    f.key = (r.binding,r.owner,maskPort) ∧
    (sparse p r decode lut ids widths).flatten = dense p r pol f.semantic := by
  obtain ⟨key,_,cover,_,_⟩ := collect_sound p (r.owner,maskPort) f ids collected
  obtain ⟨reads,_,_,_,_,_,_,order⟩ := of_decide_eq_true (Bool.and_eq_true_iff.mp ok).2
  have port : operand p = p.hiddenPort := by simp [operand,reads]
  have scores : ((List.range p.rows).filter f.semantic).map (fun t => (t,decode (physicalWord p r t))) =
      ((List.range p.rows).filter f.semantic).map (fun t => (t,pol.level (logicalWord p r t))) := by
    apply List.map_congr_left
    intro t ht
    have inside := List.mem_range.mp (List.mem_filter.mp ht).1
    rw [projection_word p r port order image inside,levels t inside]
  refine ⟨bound ▸ key,?_⟩
  simp only [sparse,dense,mask_scores,canonical_ids cover,scores,shared_row_peak,partition_covers,
    ← List.map_flatten,read_table lut pol.masses loadedTable]
  rfl

private theorem coordinate_count {h} (tree : Reduction h) (ids : List Nat) :
    (weightReads tree ids).length = ids.length * tree.columns.length := by
  induction ids with
  | nil => simp [weightReads]
  | cons t ts ih =>
    simp only [weightReads,List.flatMap_cons,List.length_append,List.length_map,List.length_cons,
      Nat.succ_mul] at ih ⊢
    rw [ih,Nat.add_comm]

/-- Exact logical projection work saved before the per-row mass conversion. -/
theorem projection_savings {h} (p : Profile h) (policy maskPort : Nat)
    (ok : legalGather p policy maskPort = true) (f : MaskReceipt (Nat × Nat)) (owner : Nat)
    (ids : List Nat) (collected : collect p (owner,maskPort) f = some ids) :
    ids.length ≤ p.rows ∧ (weightReads p.source (List.range p.rows)).length -
      (weightReads p.sparse ids).length = (p.rows-ids.length)*h := by
  obtain ⟨_,_,cover,_,_⟩ := collect_sound p _ f ids collected
  obtain ⟨_,_,_,_,_,_,cols,order⟩ := of_decide_eq_true (Bool.and_eq_true_iff.mp ok).2
  constructor
  · simpa [cover.length_eq] using (List.length_filter_le f.semantic (List.range p.rows))
  · simp [coordinate_count,order,cols.length_eq,Nat.sub_mul]

/-- A bound available at issue from the actual mask count and policy table.
    All masses are nonnegative, so each shard and prefix fit the same width. -/
theorem mass_bound (table : List Nat) (cap rowMax : Nat) (scores : List Level)
    (fits : ∀ m ∈ table, m ≤ cap) :
    total (scores.map (bin table rowMax)) ≤ scores.length * cap := by
  induction scores with
  | nil => simp [total]
  | cons x xs ih =>
    have m : (bin table rowMax x).2 ≤ cap := by
      unfold bin
      cases atDistance : table[rowMax-x.2]? with
      | none => simp
      | some value => exact fits value (List.mem_of_getElem? atDistance)
    simp only [List.map_cons,total,List.length_cons,Nat.succ_mul]
    omega

def retained (owner : Branch) (parts : List (List Bin)) (fuel : Nat) : Frozen :=
  ⟨owner,parts,parts.map total,rfl,fuel⟩

/-- The sole allowed token is its own row maximum for every hidden and set
    of weights. A state-only return can recover the exact bin on the host. -/
theorem singleton_mass {h κ} [DecidableEq κ] (p : Profile h) (pol : TablePolicy) (key : κ) (id : Nat)
    (f : MaskReceipt κ) (collected : collect p key f = some [id])
    (lut : PackedTable) (tableOK : LoadedTable lut pol.masses) (r : Row h) :
    dense p r pol f.semantic = [(id,lut.read 0)] := by
  obtain ⟨_,_,cover,_,_⟩ := collect_sound p _ f _ collected
  have one := canonical_ids cover
  simp only [List.mergeSort_singleton] at one
  simp [dense,mask_scores,← one,peak,bin,read_table lut _ tableOK]

/-- When the final hidden at this cell has no other consumer, the causal
    body still writes every layer's KV and returns all demanded peer hiddens.
    Even the hypothetical full score head at any omitted hidden gives the
    same outcome and word offset as the host's single bin. -/
theorem singleton_body {H K : Type} {h} (p : Profile h) (pol : TablePolicy) (maskPort id : Nat)
    (owner : Branch) (f : MaskReceipt (Nat × Nat × CausalChunk.Cell)) (legal : legalGather p pol.key maskPort = true)
    (privateHidden : onlyProjectionReadsHidden p = true)
    (layers : List (CausalChunk.Layer H K)) (inputs : List (CausalChunk.Row H)) (ord : Fin inputs.length)
    (collected : collect p (owner.wait,maskPort,inputs[ord].1) f = some [id])
    (lut : PackedTable) (tableOK : LoadedTable lut pol.masses)
    (headDemand otherDemand : CausalChunk.Cell → Bool) (noCapture : otherDemand inputs[ord].1 = false)
    (order : CausalChunk.Causal (inputs.map Prod.fst))
    (R fuel : Nat) (words : Nat → Nat → Fin R) :
    let keep := fun key => otherDemand key || (key != inputs[ord].1 && headDemand key)
    let reference := CausalChunk.scan CausalChunk.token layers inputs
    let body := CausalChunk.packed keep layers inputs
    body = (reference.1,reference.2.filter (fun r => keep r.1)) ∧ keep inputs[ord].1 = false ∧
    privateConsumer p.graph p.binding.graph (.maskedMass pol.key) [maskPort] = true ∧ HiddenPrivate p ∧
    ∀ row : Row h,
      let serial := dense p row pol f.semantic
      let scratch := retained owner [] fuel
      evaluate (pick [(id,lut.read 0)]) (lut.read 0) R words scratch =
        evaluate (pick serial) (total serial) R words scratch := by
  dsimp only
  refine ⟨CausalChunk.packed_refines _ _ _ order,by simpa using noCapture,
    (Bool.and_eq_true_iff.mp legal).1,hidden_scan p privateHidden,?_⟩
  intro row
  rw [singleton_mass p pol _ id f collected lut tableOK row]
  simp [total]

/-- At original-ticket retirement, the packed row is the serial sampler
    on the *source score words*, including unsupported and suspended outcomes. -/
theorem sampled_return {h} (p : Profile h) (r : Row h) (pol : TablePolicy) (maskPort : Nat)
    (decode : Word → Nat) (lut : PackedTable) (loadedTable : LoadedTable lut pol.masses)
    (levels : ∀ t, t < p.rows → decode (logicalWord p r t) = pol.level (logicalWord p r t))
    (f : MaskReceipt (Nat × Nat)) (ids widths : List Nat) (ok : legalGather p pol.key maskPort = true)
    (bound : r.binding = p.binding) (collected : collect p (r.owner,maskPort) f = some ids)
    (image : ∀ a, a < p.rows*h → r.physical a = pack h r.logical a)
    (owner : Branch) (fuel R : Nat) (words : Nat → Nat → Fin R) (rows : List Frozen) (ordinal : Nat)
    (ownerKey : owner.wait = r.owner)
    (original : rows[ordinal]? = some (retained owner (sparse p r decode lut ids widths) fuel)) :
    (rows.map (fun x => (x.owner,evaluate x.choose x.sums.sum R words x)))[ordinal]? =
      some (owner,evaluate (pick (dense p r pol f.semantic)) (total (dense p r pol f.semantic))
        R words (retained owner [] fuel)) ∧ f.key = (r.binding,owner.wait,maskPort) := by
  obtain ⟨key,exactImage⟩ := from_projection p r pol maskPort decode lut loadedTable levels f ids widths ok bound collected image
  refine ⟨?_,ownerKey ▸ key⟩
  rw [row_in_any_pack R words _ _ _ original]
  simp only [retained,exactImage]
  rfl

/-- Per-step physical placement and qualification can change with the actor's
    adopted token. The logical reference uses that step's loaded operands and mask. -/
structure Issued {h} (p : Profile h) (maskPort : Nat) (decode : Word → Nat)
    (lut : PackedTable) (pol : TablePolicy) (owner : Branch) where
  row : Row h
  mask : MaskReceipt (Nat × Nat)
  ids : List Nat
  widths : List Nat
  fuel : Nat
  rows : List Frozen
  ordinal : Nat
  binding : row.binding = p.binding
  owns : owner.wait = row.owner
  receipt : collect p (row.owner,maskPort) mask = some ids
  weights : ∀ a, a < p.rows*h → row.physical a = pack h row.logical a
  levels : ∀ t, t < p.rows → decode (logicalWord p row t) = pol.level (logicalWord p row t)
  original : rows[ordinal]? = some (retained owner (sparse p row decode lut ids widths) fuel)

theorem trajectory_from_scores {h} (p : Profile h) (pol : TablePolicy) (maskPort : Nat)
    (decode : Word → Nat) (lut : PackedTable) (tableOK : LoadedTable lut pol.masses)
    (ok : legalGather p pol.key maskPort = true) (issue : (b : Branch) → Issued p maskPort decode lut pol b)
    (R : Nat) (words : Nat → Nat → Fin R) (review : Branch → Nat → Option (Nat × Bool))
    (horizon : Nat) (initial : Branch) :
    trajectory (fun b =>
      let i := issue b
      (i.rows.map (fun x => (x.owner,evaluate x.choose x.sums.sum R words x)))[i.ordinal]?)
      review horizon initial =
    trajectory (fun b =>
      let i := issue b
      let bins := dense p i.row pol i.mask.semantic
      some (b,evaluate (pick bins) (total bins) R words (retained b [] i.fuel)))
      review horizon initial := by
  congr 1
  funext b
  let i := issue b
  exact (sampled_return p i.row pol maskPort decode lut tableOK i.levels i.mask i.ids i.widths
    ok i.binding i.receipt i.weights b i.fuel R words i.rows i.ordinal i.owns i.original).1

section Checks
private def g : UseGraph :=
  ⟨8,[1,3],[],⟨2,.project,some [1]⟩,⟨4,.maskedMass 18,some [2,3]⟩,[],[4]⟩
private def p : Profile 1 :=
  ⟨⟨7,1,8,3,18,5,1⟩,g,1,4,4,4,.product 0,.product 0⟩
example : legalGather p 18 3 = true := by decide
example : onlyProjectionReadsHidden p = true := by decide
example : let tapped := {p with graph := {g with outputs := [1,4]}}
          legalGather tapped 18 3 = true ∧ onlyProjectionReadsHidden tapped = false := by decide
example : onlyProjectionReadsHidden {p with graph := {g with afterNodes := [⟨5,.other,some [1]⟩]}} = false := by decide
example : legalGather p 19 3 = false ∧ legalGather p 18 1 = false := by decide
example : legalGather {p with graph := {g with outputs := [2,4]}} 18 3 = false := by decide
example : legalGather {p with graph := {g with afterNodes := [⟨5,.other,some [2]⟩]}} 18 3 = false := by decide
example : legalGather {p with graph := {g with pick := {g.pick with kind := .maskedGreedy}}} 18 3 = false := by decide
end Checks

end Kontinuum.SampledHead
