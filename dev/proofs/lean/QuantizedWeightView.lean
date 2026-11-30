-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import MaskedHeadLowering

namespace Kontinuum.QuantizedWeightView
open MaskedHead

/-- Independent quantized reference. Each group has 32 ordered codes and a
    binary16 scale bit pattern. The rounding that produced these is upstream. -/
structure Groups where
  code : Nat → Fin 16
  scale : Nat → Fin 65536

inductive Layout | split | scaleFirst deriving DecidableEq

def codeBase : Layout → Nat → Nat
  | .split, g => 16*g
  | .scaleFirst, g => 18*g+2

def scaleBase : Layout → Nat → Nat → Nat
  | .split, count, g => 16*count+2*g
  | .scaleFirst, _, g => 18*g

def codeByte (s : Groups) (g j : Nat) :=
  (s.code (32*g+2*j)).val + 16*(s.code (32*g+2*j+1)).val

def scaleByte (s : Groups) (g hi : Nat) :=
  if hi = 0 then (s.scale g).val % 256 else (s.scale g).val / 256

/-- Independent sequential encoding indexed by the byte's offset. -/
def fileByte (s : Groups) (layout : Layout) (count i : Nat) : Nat :=
  match layout with
  | .split => if i < 16*count then codeByte s (i/16) (i%16)
      else scaleByte s ((i-16*count)/2) ((i-16*count)%2)
  | .scaleFirst => if i%18 < 2 then scaleByte s (i/18) (i%18)
      else codeByte s (i/18) (i%18-2)

structure View where
  layout : Layout
  base : Nat
  capacity : Nat       -- exclusive resource end
  addressLimit : Nat   -- exclusive ABI address limit
  byteAt : Nat → Fin 256

/-- Contents can be checked at preparation. A dispatch retains this immutable
    image through retirement. The interleaved example uses scalar byte access. -/
def checksImage (v : View) (s : Groups) (count : Nat) : Bool :=
  decide (v.base+18*count ≤ v.capacity ∧ v.base+18*count ≤ v.addressLimit ∧
          (v.layout = .split → v.base%16 = 0)) &&
  (List.range (18*count)).all (fun i => (v.byteAt (v.base+i)).val == fileByte s v.layout count i)

private theorem codeByte_fits (s : Groups) (g j : Nat) : codeByte s g j < 256 := by
  have lo := (s.code (32*g+2*j)).isLt
  have hi := (s.code (32*g+2*j+1)).isLt
  unfold codeByte
  omega

private theorem scaleByte_fits (s : Groups) (g hi : Nat) : scaleByte s g hi < 256 := by
  have bound := (s.scale g).isLt
  unfold scaleByte
  split <;> omega

def prepared (s : Groups) (l : Layout) (count base : Nat) : View where
  layout := l
  base := base
  capacity := base+18*count
  addressLimit := base+18*count
  byteAt := fun a => ⟨fileByte s l count (a-base), by
    cases l <;> simp only [fileByte] <;> split <;> first | apply codeByte_fits | apply scaleByte_fits⟩

theorem prepared_checks (s : Groups) (l : Layout) (count base : Nat)
    (aligned : l = .split → base%16 = 0) : checksImage (prepared s l count base) s count = true := by
  apply Bool.and_eq_true_iff.mpr
  exact ⟨decide_eq_true ⟨Nat.le_refl _,Nat.le_refl _,aligned⟩,
    List.all_eq_true.mpr (fun i _ => by simp [prepared])⟩

private theorem byte_exact (ok : checksImage v s count = true) (inside : i < 18*count) :
    (v.byteAt (v.base+i)).val = fileByte s v.layout count i := by
  exact beq_iff_eq.mp (List.all_eq_true.mp (Bool.and_eq_true_iff.mp ok).2 i (List.mem_range.mpr inside))

private theorem offsets (l : Layout) (g count j : Nat) (group : g < count) (pair : j < 16) :
    codeBase l g+j < 18*count ∧ scaleBase l count g+1 < 18*count := by
  cases l <;> simp only [codeBase,scaleBase] <;> omega

theorem address_fits (ok : checksImage v s count = true) (group : g < count) (pair : j < 16) :
    ∀ addr ∈ [v.base+(codeBase v.layout g+j),v.base+scaleBase v.layout count g,
              v.base+(scaleBase v.layout count g+1)], addr < v.capacity ∧ addr < v.addressLimit := by
  have bound := of_decide_eq_true (Bool.and_eq_true_iff.mp ok).1
  obtain ⟨a,b⟩ := offsets v.layout g count j group pair
  simp only [List.mem_cons,List.not_mem_nil,or_false]
  intro x hx
  rcases hx with rfl|rfl|rfl <;> omega

private theorem code_address (s : Groups) (l : Layout) (group : g < count) (pair : j < 16) :
    fileByte s l count (codeBase l g+j) = codeByte s g j := by
  cases l <;> simp only [codeBase] <;> simp only [fileByte] <;> split
  all_goals first | omega | (congr 1 <;> omega)

private theorem scale_address (s : Groups) (l : Layout) (hi : Nat) (byte : hi < 2) :
    fileByte s l count (scaleBase l count g+hi) = scaleByte s g hi := by
  cases l <;> simp only [scaleBase] <;> simp only [fileByte] <;> split
  all_goals first | omega | (congr 1 <;> omega)

def operands (v : View) (count a : Nat) : Nat × Nat :=
  let g := a/32
  let loadByte := fun i => (v.byteAt (v.base+i)).val
  let b := loadByte (codeBase v.layout g+(a%32)/2)
  let sc := scaleBase v.layout count g
  (if a%2 = 0 then b%16 else b/16,loadByte sc + 256*loadByte (sc+1))

/-- One component of Metal's uint4 fetch, interpreted as a little-endian word.
    Taking floor(word/16^lane) modulo 16 models the unsigned shift and mask. -/
def wordLE (v : View) (start : Nat) :=
  let b := fun j => (v.byteAt (start+j)).val
  b 0 + 256*(b 1 + 256*(b 2 + 256*b 3))

private theorem word_lane (v : View) (start lane : Nat) (small : lane < 8) :
    (wordLE v start / 16^lane)%16 =
      let b := (v.byteAt (start+lane/2)).val
      if lane%2 = 0 then b%16 else b/16 := by
  have b0 := (v.byteAt start).isLt
  have b1 := (v.byteAt (start+1)).isLt
  have b2 := (v.byteAt (start+2)).isLt
  have b3 := (v.byteAt (start+3)).isLt
  have cases8 : lane = 0 ∨ lane = 1 ∨ lane = 2 ∨ lane = 3 ∨
      lane = 4 ∨ lane = 5 ∨ lane = 6 ∨ lane = 7 := by omega
  rcases cases8 with rfl|rfl|rfl|rfl|rfl|rfl|rfl|rfl <;> simp [wordLE] <;> omega

def vectorCode (v : View) (a : Nat) :=
  let start := v.base+16*(a/32)+4*((a%32)/8)
  (wordLE v start / 16^(a%8))%16

theorem vector_read (v : View) (splitLayout : v.layout = .split) (count a : Nat) :
    vectorCode v a = (operands v count a).1 := by
  unfold vectorCode
  rw [word_lane _ _ _ (Nat.mod_lt _ (by decide))]
  simp only [operands,splitLayout,codeBase]
  have byte : v.base+16*(a/32)+4*((a%32)/8)+(a%8)/2 = v.base+(16*(a/32)+(a%32)/2) := by omega
  rw [byte,show a%8%2 = a%2 by omega]

theorem exact_operands (ok : checksImage v s count = true) (inside : a < 32*count) :
    operands v count a = ((s.code a).val,(s.scale (a/32)).val) := by
  let g := a/32
  let j := (a%32)/2
  have group : g < count := by dsimp [g]; omega
  have pair : j < 16 := by dsimp [j]; omega
  obtain ⟨cb,sb⟩ := offsets v.layout g count j group pair
  have code := (byte_exact ok cb).trans (code_address s v.layout group pair)
  have low := (byte_exact ok (by omega : scaleBase v.layout count g < 18*count)).trans
    (scale_address (g := g) (count := count) s v.layout 0 (by decide))
  have high := (byte_exact ok sb).trans
    (scale_address (g := g) (count := count) s v.layout 1 (by decide))
  change (if a%2 = 0 then (v.byteAt (v.base+(codeBase v.layout g+j))).val%16
          else (v.byteAt (v.base+(codeBase v.layout g+j))).val/16,
          (v.byteAt (v.base+scaleBase v.layout count g)).val +
          256*(v.byteAt (v.base+(scaleBase v.layout count g+1))).val) = _
  rw [code,low,high]
  apply Prod.ext
  · simp only [codeByte]
    have lim := (s.code (32*g+2*j)).isLt
    have pos : 32*g+2*j = a-a%2 := by dsimp [g,j]; omega
    split
    · rename_i even
      rw [show 32*g+2*j = a by omega]
      have := (s.code a).isLt
      omega
    · rename_i odd
      rw [show 32*g+2*j+1 = a by omega]
      omega
  · simp only [scaleByte,ite_eq_right (by decide : (1:Nat) ≠ 0)]
    exact Nat.mod_add_div _ _

abbrev Decoder := Nat → Nat → Word
def pairAt (s : Groups) (a : Nat) := ((s.code a).val,(s.scale (a/32)).val)

/-- Distinct operands of exactly this bound tensor. A loader can produce
    the same set during packing and retain the receipt for the image. -/
def decodersAgree (s : Groups) (count : Nat) (ref actual : Decoder) : Bool :=
  ((List.range (32*count)).map (pairAt s)).eraseDups.all fun (q,d) => ref q d == actual q d

theorem same_decoder (s : Groups) (count : Nat) (f : Decoder) : decodersAgree s count f f = true := by
  exact List.all_eq_true.mpr (fun _ _ => beq_self_eq_true _)

theorem agreement_iff (bytes : checksImage v s count = true) (ref actual : Decoder) :
    decodersAgree s count ref actual = true ↔ ∀ a < 32*count,
      actual (operands v count a).1 (operands v count a).2 = ref (s.code a).val (s.scale (a/32)).val := by
  simp only [decodersAgree,List.all_eq_true,List.mem_eraseDups,List.mem_map]
  constructor
  · intro all a ha
    rw [exact_operands bytes ha]
    exact (beq_iff_eq.mp (all (pairAt s a) ⟨a,List.mem_range.mpr ha,rfl⟩)).symm
  · intro all p hp
    obtain ⟨a,ha,rfl⟩ := hp
    have law := all a (List.mem_range.mp ha)
    rw [exact_operands bytes (List.mem_range.mp ha)] at law
    exact beq_iff_eq.mpr law.symm

def bind {h} (row : Row h) (s : Groups) (v : View) (count : Nat)
    (ref actual : Decoder) : Row h :=
  {row with
    extent := 32*count
    logical := fun t i => ref (s.code (t*h+i)).val (s.scale ((t*h+i)/32)).val
    physical := fun a => let (q,d) := operands v count a; actual q d}

theorem reference_image {h} (r : Row h) (ok : checksImage v s count = true)
    (agree : decodersAgree s count ref actual = true) (a : Nat) (inside : a < 32*count) :
    (bind r s v count ref actual).physical a = pack h (bind r s v count ref actual).logical a := by
  simp only [bind,pack]
  rw [Nat.div_add_mod' a h]
  exact (agreement_iff ok ref actual).mp agree a inside

theorem masked_plan {h F} (p : Profile h) (seed : Row h) (frame : IRState F)
    (f : MaskReceipt Nat) (ids : List Nat) (plan : EngineRefinement.Plan Op Unit)
    (s : Groups) (v : View) (blocksPerRow : Nat) (width : h = 32*blocksPerRow)
    (ok : checksImage v s (p.rows*blocksPerRow) = true)
    (ref actual : Decoder) (agree : decodersAgree s (p.rows*blocksPerRow) ref actual = true)
    (bound : seed.binding = p.binding)
    (accepted : EngineRefinement.admit (registry p F) (graphIR p) [region] = some plan)
    (collected : collect p seed.owner f = some ids) :
    let r := bind seed s v (p.rows*blocksPerRow) ref actual
    let row := {r with candidates := ids,allowed := f.semantic}
    (sourceEval p row frame).out = plan.regions.foldl (fun out _ => gather p row out) frame.out := by
  have size : p.rows*h = 32*(p.rows*blocksPerRow) :=
    (congrArg (p.rows * ·) width).trans (by ac_rfl)
  apply from_worker_to_plan p f (bind seed s v _ ref actual) frame ids plan accepted collected bound
  · exact Nat.le_of_eq size
  · intro a ha
    exact reference_image seed ok agree a (size ▸ ha)

namespace RoundingExample

/-- A one-hot input and two 32-column rows, in the positive normal range.
    The other 31 products are exactly zero. -/
def source : Groups where
  code a := if a%32 = 31 then 15 else if a = 0 then 11 else if a = 32 then 10 else 8
  scale g := if g = 0 then 0x3c01 else 0x3e02

/-- Scales here are binary16 in [1,2). The positive products near three
    are exact binary32 multiples of 1/1024. Binary16 has spacing 2/1024
    in this binade. Ties select the even significand. -/
def halfProduct (n : Nat) :=
  if n%2 = 0 then n else if n%4 = 1 then n-1 else n+1

def score (v : View) (round : Nat → Nat) (t : Nat) :=
  let (q,d) := operands v 2 (t*32)
  round ((q-8)*(1024+(d-0x3c00)))

def winner (v : View) (round : Nat → Nat) :=
  StructuredBatch.Greedy.selected 2
    (StructuredBatch.Greedy.laneMax 2 (fun _ => true) (score v round) [0,1])

theorem unpack_changes_winner (l : Layout) :
    let v := prepared source l 2 16
    score v halfProduct 0 = 3076 ∧ score v halfProduct 1 = 3076 ∧
    score v id 0 = 3075 ∧ score v id 1 = 3076 ∧
    winner v halfProduct = some 0 ∧ winner v id = some 1 := by
  cases l <;> decide

end RoundingExample
#print axioms prepared_checks
#print axioms agreement_iff
#print axioms masked_plan
#print axioms RoundingExample.unpack_changes_winner
end Kontinuum.QuantizedWeightView
