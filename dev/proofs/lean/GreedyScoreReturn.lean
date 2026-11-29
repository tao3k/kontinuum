-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import MaskedHeadLowering

namespace Kontinuum.GreedyScoreReturn
open StructuredBatch.Greedy
abbrev Word := BitVec 32
local notation "mantissa" => (8388608 : Nat)
local notation "signBit" => (2147483648 : Nat)
local notation "infinity" => (2139095040 : Nat)
local notation "invalidKey" => (18446744073709551615 : Nat)

def magnitude (w : Word) := w.toNat % signBit
def negative (w : Word) : Bool := decide (w.toNat ≥ signBit)
def rank (w : Word) := if negative w then infinity-magnitude w else infinity+magnitude w

/-- Finite binary32 magnitudes measured in exact units of 2^-149. At the
    infinity encoding, the next binade start is an ordering marker above
    every finite magnitude. No arithmetic is performed on infinity. -/
def first : Nat → Nat
  | 0 => 0
  | e+1 => mantissa*2^e
def step : Nat → Nat
  | 0 => 1
  | e+1 => 2^e
def units (m : Nat) := first (m/mantissa) + (m%mantissa)*step (m/mantissa)

private theorem next_binade (e : Nat) : first (e+1) = first e + mantissa*step e := by
  cases e with
  | zero => decide
  | succ e => simp only [first,step,Nat.pow_succ,Nat.mul_two,Nat.mul_add]

private theorem unit_succ (m : Nat) : units m < units (m+1) := by
  have pos : 0 < step (m/mantissa) := by cases m/mantissa with
    | zero => decide
    | succ e => exact Nat.pow_pos (by decide)
  by_cases last : m%mantissa = mantissa-1
  · have bound := Nat.mul_lt_mul_of_pos_right (by decide : mantissa-1 < mantissa) pos
    simp only [units,show (m+1)/mantissa = m/mantissa+1 by omega,
      show (m+1)%mantissa = 0 by omega,last,next_binade,Nat.zero_mul,Nat.add_zero]
    omega
  · simp only [units,show (m+1)/mantissa = m/mantissa by omega,
      show (m+1)%mantissa = m%mantissa+1 by omega,Nat.add_mul,Nat.one_mul]
    omega

private theorem unit_lt {x y : Nat} (h : x < y) : units x < units y := by
  induction h with
  | refl => exact unit_succ _
  | step _ ih => exact Nat.lt_trans ih (unit_succ _)

private theorem unit_le {x y : Nat} (h : x ≤ y) : units x ≤ units y := by
  rcases Nat.lt_or_eq_of_le h with h|rfl
  · exact Nat.le_of_lt (unit_lt h)
  · exact Nat.le_refl _

/-- Offset exact signed value, with distinct endpoints for -inf and +inf. -/
def numeric (w : Word) := if negative w then units infinity - units (magnitude w)
  else units infinity + units (magnitude w)

private def expand (r : Nat) := if r ≤ infinity then units infinity-units (infinity-r)
  else units infinity+units (r-infinity)

private theorem expand_lt {x y : Nat} (h : x < y) : expand x < expand y := by
  have zero : units 0 = 0 := by decide
  by_cases hy : y ≤ infinity
  · have less := unit_lt (show infinity-y < infinity-x by omega)
    have lim := unit_le (show infinity-x ≤ infinity by omega)
    simp only [expand,ite_eq_left hy,ite_eq_left (by omega : x ≤ infinity)]; omega
  · have pos := unit_lt (show 0 < y-infinity by omega)
    by_cases hx : x ≤ infinity
    · simp only [expand,ite_eq_right hy,ite_eq_left hx]; omega
    · have less := unit_lt (show x-infinity < y-infinity by omega)
      simp only [expand,ite_eq_right hx,ite_eq_right hy]; omega

private theorem expanded (w : Word) (ok : magnitude w ≤ infinity) : expand (rank w) = numeric w := by
  cases s : negative w
  · by_cases z : magnitude w = 0
    · have zero : units 0 = 0 := by decide
      simp [rank,numeric,expand,s,z,zero]
    · simp [rank,numeric,expand,s,show ¬ infinity + magnitude w ≤ infinity by omega]
  · simp [rank,numeric,expand,s,show infinity-(infinity-magnitude w) = magnitude w by omega]

theorem rank_order (x y : Word) (hx : magnitude x ≤ infinity) (hy : magnitude y ≤ infinity) :
    (rank x < rank y ↔ numeric x < numeric y) ∧ (rank x = rank y ↔ numeric x = numeric y) := by
  rw [← expanded x hx,← expanded y hy]
  rcases Nat.lt_trichotomy (rank x) (rank y) with h|h|h
  · have := expand_lt h; omega
  · simp [h]
  · have := expand_lt h; omega

inductive Result | empty | invalidScore | token (id : Nat) deriving Repr, DecidableEq
def Valid (words : Nat → Word) : Result → Prop
  | .token t => t < signBit ∧ magnitude (words t) ≤ infinity
  | _ => True

/-- Reference comparison uses exact numeric values and smallest eligible ID. -/
def choose (w : Nat → Word) : Result → Result → Result
  | .invalidScore,_ | _,.invalidScore => .invalidScore
  | .empty,b => b
  | a,.empty => a
  | .token i,.token j => if numeric (w i) > numeric (w j) ∨ (numeric (w i) = numeric (w j) ∧ i < j)
                         then .token i else .token j

def encode (w : Nat → Word) : Result → Nat
  | .empty => 0
  | .invalidScore => invalidKey
  | .token t => priority signBit (rank (w t)) t

private theorem token_bounds (w : Nat → Word) (t : Nat) (ok : Valid w (.token t)) :
    0 < encode w (.token t) ∧ encode w (.token t) < invalidKey := by
  have mag := ok.2
  simp only [encode,priority,rank]
  split <;> omega

private theorem valid_choose (w : Nat → Word) (a b : Result) (ha : Valid w a) (hb : Valid w b) :
    Valid w (choose w a b) := by
  cases a <;> cases b <;> simp only [choose] <;> first | assumption | trivial | (split <;> assumption)

theorem combine_key (w : Nat → Word) (a b : Result) (ha : Valid w a) (hb : Valid w b) :
    encode w (choose w a b) = max (encode w a) (encode w b) := by
  cases a with
  | empty => cases b <;> exact (Nat.zero_max _).symm
  | invalidScore =>
    cases b with
    | empty => exact (Nat.max_zero _).symm
    | invalidScore => exact (Nat.max_self _).symm
    | token j => exact (Nat.max_eq_left (Nat.le_of_lt (token_bounds w j hb).2)).symm
  | token i =>
    cases b with
    | empty => exact (Nat.max_zero _).symm
    | invalidScore => exact (Nat.max_eq_right (Nat.le_of_lt (token_bounds w i ha).2)).symm
    | token j =>
      simp only [choose]
      have ord := order signBit (rank (w i)) i (rank (w j)) j ha.1 hb.1
      have lt := (rank_order (w j) (w i) hb.2 ha.2).1
      have eq := (rank_order (w i) (w j) ha.2 hb.2).2
      split <;> rename_i side <;> simp only [encode]
      · exact (Nat.max_eq_left (by omega)).symm
      · exact (Nat.max_eq_right (by omega)).symm

def leaf (width : Nat) (allow : Nat → Bool) (w : Nat → Word) (t : Nat) : Result :=
  if t < width ∧ allow t then
    if magnitude (w t) ≤ infinity then .token t else .invalidScore
  else .empty

def serial (width : Nat) (allow : Nat → Bool) (w : Nat → Word) (ids : List Nat) :=
  ids.foldr (fun t acc => choose w (leaf width allow w t) acc) .empty

private theorem invalid_choose (w : Nat → Word) (a b : Result) :
    choose w a b = .invalidScore ↔ a = .invalidScore ∨ b = .invalidScore := by
  cases a <;> cases b <;> simp [choose] <;> split <;> simp

theorem invalid_iff (width : Nat) (allow : Nat → Bool) (w : Nat → Word) (ids : List Nat) :
    serial width allow w ids = .invalidScore ↔
      ∃ t ∈ ids, t < width ∧ allow t = true ∧ infinity < magnitude (w t) := by
  induction ids with
  | nil => simp [serial]
  | cons t ts ih =>
    change choose w (leaf width allow w t) (serial width allow w ts) = _ ↔ _
    have single : leaf width allow w t = .invalidScore ↔
        t < width ∧ allow t = true ∧ infinity < magnitude (w t) := by
      by_cases allowed : t < width ∧ allow t = true
      · simp [leaf,allowed]
      · simp [leaf,allowed]
        grind
    rw [invalid_choose,ih,single]
    constructor
    · rintro (h | ⟨i, hi, h⟩)
      · exact ⟨t, List.mem_cons_self, h⟩
      · exact ⟨i, List.mem_cons_of_mem _ hi, h⟩
    · rintro ⟨i, hi, h⟩
      rcases List.mem_cons.mp hi with rfl | hi
      · exact Or.inl h
      · exact Or.inr ⟨i, hi, h⟩

/-- Even after seeing a maximal ordered score, omitting one eligible word
    cannot be correct for all raw inputs. A provider can instead certify the
    omitted words under a stronger domain or eliminate masked-out IDs. -/
theorem unread_eligible (width : Nat) (allow : Nat → Bool) (ids : List Nat) (t : Nat)
    (member : t ∈ ids) (inside : t < width) (on : allow t = true) :
    let normal := fun _ : Nat => (0x7f800000 : Word)
    let changed := fun i => if i = t then (0x7fc00001 : Word) else normal i
    (∀ i, i ≠ t → normal i = changed i) ∧ serial width allow normal ids ≠ serial width allow changed ids := by
  dsimp only
  refine ⟨fun i different => by simp [different],?_⟩
  have poisoned := (invalid_iff width allow (fun i => if i = t then (0x7fc00001 : Word) else 0x7f800000) ids).2
    ⟨t,member,inside,on,by simp; decide⟩
  rw [poisoned,ne_eq,invalid_iff]
  have clean : ¬ infinity < magnitude (0x7f800000 : Word) := by decide
  rintro ⟨_,_,_,_,h⟩
  exact clean h

private theorem leaf_valid (fits : width ≤ signBit) (allow : Nat → Bool) (w : Nat → Word) (t : Nat) :
    Valid w (leaf width allow w t) := by
  simp only [leaf]; split <;> try trivial
  split <;> simp_all [Valid] <;> omega

def key (v : Nat) (allow : Nat → Bool) (w : Nat → Word) (t : Nat) :=
  encode w (leaf v allow w t)

private theorem serial_fold (fits : width ≤ signBit) (allow : Nat → Bool) (w : Nat → Word) (ids : List Nat) :
    Valid w (serial width allow w ids) ∧ encode w (serial width allow w ids) =
      maximum (ids.map (key width allow w)) := by
  induction ids with
  | nil => exact ⟨True.intro,rfl⟩
  | cons t ts ih =>
    exact ⟨valid_choose _ _ _ (leaf_valid fits ..) ih.1,
      (combine_key _ _ _ (leaf_valid fits ..) ih.1).trans (congrArg (max _) ih.2)⟩

def unpack (key : Nat) : Result :=
  if key = invalidKey then .invalidScore else ((selected signBit key).map Result.token).getD .empty

private theorem roundtrip (w : Nat → Word) (r : Result) (ok : Valid w r) : unpack (encode w r) = r := by
  cases r with
  | empty | invalidScore => rfl
  | token t =>
    have small := (token_bounds w t ok).2
    unfold unpack
    rw [ite_eq_right (Nat.ne_of_lt small)]
    simp only [encode,recover signBit _ t ok.1,Option.map_some,Option.getD_some]

theorem fits_u64 (fits : v ≤ signBit) (allow : Nat → Bool) (w : Nat → Word) (t : Nat) :
    (BitVec.ofNat 64 (key v allow w t)).toNat = key v allow w t := by
  have ok := leaf_valid fits allow w t
  have bound : key v allow w t < 2^64 := by
    unfold key
    cases eq : leaf v allow w t with
    | empty => exact (by decide : 0 < 2^64)
    | invalidScore => exact (by decide : invalidKey < 2^64)
    | token i =>
      rw [eq] at ok
      exact Nat.lt_trans (token_bounds w i ok).2 (by decide)
  exact Nat.mod_eq_of_lt bound

def lanes (v : Nat) (allow : Nat → Bool) (w : Nat → Word) (parts : List (List Nat)) :=
  maximum (parts.map (fun xs => maximum (xs.map (key v allow w))))

private theorem flattened (f : Nat → Nat) (ps : List (List Nat)) :
    maximum (ps.map (fun xs => maximum (xs.map f))) = maximum (ps.flatten.map f) := by
  induction ps with
  | nil => rfl
  | cons p ps ih => simp only [List.map_cons,maximum,List.flatten_cons,List.map_append,max_append,ih]

/-- Every lane contributes one unsigned maximum. Reordering the original
    IDs or splitting the tree preserves the complete row result. -/
theorem packed (fits : width ≤ signBit) (allow : Nat → Bool) (w : Nat → Word)
    (ids : List Nat) (parts : List (List Nat)) (cover : parts.flatten.Perm ids) :
    unpack (lanes width allow w parts) = serial width allow w ids := by
  obtain ⟨valid,eq⟩ := serial_fold fits allow w ids
  unfold lanes
  rw [flattened, reorder (cover.map _), ← eq, roundtrip w _ valid]

private theorem mask_filter (width : Nat) (w : Nat → Word) (allow : Nat → Bool) (ids : List Nat) :
    maximum ((ids.filter allow).map (key width (fun _ => true) w)) =
      maximum (ids.map (key width allow w)) := by
  induction ids with
  | nil => rfl
  | cons t ts ih =>
    cases bit : allow t <;> simp [bit,List.map_cons,maximum,ih,key,leaf,encode]

/-- Source ModelSpec projection words feed the serial policy. A gathered
    kernel computes words only for the complete frozen worker candidates.
    The reduction observes raw words before any rank conversion. -/
theorem from_projection {h} (p : MaskedHead.Profile h) (r : MaskedHead.Row h)
    (legal : MaskedHead.legal p = true) (loaded : MaskedHead.Loaded p r)
    (fits : p.rows ≤ signBit) (parts : List (List Nat)) (cover : parts.flatten.Perm r.candidates) :
    unpack (lanes p.rows (fun _ => true) (MaskedHead.physicalWord p r) parts) =
      serial p.rows (MaskedHead.eligible p r) (MaskedHead.logicalWord p r) (List.range p.rows) := by
  let ids := (List.range p.rows).filter (MaskedHead.eligible p r)
  have cells : ids.map (key p.rows (fun _ => true) (MaskedHead.physicalWord p r)) =
      ids.map (key p.rows (fun _ => true) (MaskedHead.logicalWord p r)) := by
    apply List.map_congr_left
    intro t ht
    have inside := List.mem_range.mp (List.mem_filter.mp ht).1
    have same := MaskedHead.same_word p r legal loaded inside
    by_cases regular : magnitude (MaskedHead.logicalWord p r t) ≤ infinity
    · simp [key,leaf,inside,same,regular,encode]
    · simp [key,leaf,inside,same,regular,encode]
  unfold lanes
  rw [flattened, reorder ((cover.trans loaded.exactIds).map _),cells,mask_filter]
  obtain ⟨valid,eq⟩ := serial_fold fits (MaskedHead.eligible p r) (MaskedHead.logicalWord p r) (List.range p.rows)
  rw [← eq,roundtrip _ _ valid]

def wire : Result → Int
  | .empty => -1
  | .invalidScore => -2
  | .token t => Int.ofNat t

def readWire (n : Int) : Option Result :=
  if n = -1 then some .empty else if n = -2 then some .invalidScore
  else if 0 ≤ n ∧ n < signBit then some (.token n.toNat) else none

theorem wire_exact (r : Result) (ok : Valid w r) : readWire (wire r) = some r := by
  cases r with
  | empty | invalidScore => rfl
  | token t =>
    have bound := ok.1
    simp [readWire,wire]; omega

/-- The frozen table belongs to the successful ticket. Whole-vector length
    and original ordinal are checked before returning either a fault or ID. -/
def retain (table : List K) (words : List Int) (i : Nat) : Option (K × Result) := do
  guard (words.length = table.length)
  let owner ← table[i]?
  let word ← words[i]?
  return (owner,← readWire word)

structure Issued (K : Type) where
  owner : K
  hidden : Nat
  profile : MaskedHead.Profile hidden
  row : MaskedHead.Row hidden
  groups : List (List Nat)
  legal : MaskedHead.legal profile = true
  loaded : MaskedHead.Loaded profile row
  fits : profile.rows ≤ signBit
  cover : groups.flatten.Perm row.candidates

def Issued.reference (q : Issued K) :=
  serial q.profile.rows (MaskedHead.eligible q.profile q.row) (MaskedHead.logicalWord q.profile q.row)
    (List.range q.profile.rows)
def Issued.word (q : Issued K) :=
  wire (unpack (lanes q.profile.rows (fun _ => true) (MaskedHead.physicalWord q.profile q.row) q.groups))

theorem original_row (table : List (Issued K)) (atRow : table[i]? = some q) :
    retain (table.map Issued.owner) (table.map Issued.word) i = some (q.owner,q.reference) := by
  have same : q.word = wire q.reference := congrArg wire (from_projection q.profile q.row q.legal q.loaded q.fits q.groups q.cover)
  have valid := (serial_fold q.fits (MaskedHead.eligible q.profile q.row) (MaskedHead.logicalWord q.profile q.row)
    (List.range q.profile.rows)).1
  simp [retain,guard,List.getElem?_map,atRow,same,wire_exact q.reference valid]

#print axioms from_projection
#print axioms original_row

namespace PackedDecode
open StructuredBatch.PackedDecode

/-- A surviving row forces a full-width copy on the current ABI. Reading
    its original ordinal then yields its exact reference result. Other rows
    may have been refused before submit or revoked after submit. -/
theorem surviving_row [DecidableEq T] [DecidableEq K] (ticket : T)
    (pushes : List (Issued K × Option Nat)) (table : List (Issued K))
    (built : freezeFrom 0 pushes = some table) (atRow : (appended pushes)[i]? = some q)
    (reports : List (Revocation T K)) (live : Revocation T K → Prop)
    (sound : ∀ ack ∈ reports, ¬ live ack) (current : live ⟨ticket,i,q.owner⟩) :
    allRevoked ticket (table.map Issued.owner) reports = false ∧
      retain (table.map Issued.owner) (table.map Issued.word) i = some (q.owner,q.reference) := by
  obtain ⟨keep, physical⟩ := live_ordinal Issued.owner ticket pushes table built atRow reports live sound current
  exact ⟨keep, original_row table physical⟩

end PackedDecode

#print axioms PackedDecode.surviving_row

namespace SharedProjection

/-- Append only scores not already requested by an earlier row. The mask
    receipts give duplicate-free original token IDs in arbitrary order. -/
def extend (a b : List Nat) := a ++ b.filter (fun t => decide (t ∉ a))

theorem covers {a b : List Nat} : t ∈ extend a b ↔ t ∈ a ∨ t ∈ b := by
  by_cases h : t ∈ a <;> simp [extend,h]

theorem no_duplicate {a b : List Nat} (ha : a.Nodup) (hb : b.Nodup) :
    (extend a b).Nodup := by
  apply List.nodup_append.mpr
  exact ⟨ha,hb.filter _,fun x hx y hy eq => (of_decide_eq_true (List.mem_filter.mp hy).2) (eq ▸ hx)⟩

theorem projections_saved (a b : List Nat) :
    (extend a b).length + (b.filter (fun t => decide (t ∈ a))).length = a.length + b.length := by
  have partition : ∀ xs : List Nat,
      (xs.filter (fun t => decide (t ∉ a))).length + (xs.filter (fun t => decide (t ∈ a))).length = xs.length := by
    intro xs
    induction xs with
    | nil => rfl
    | cons t ts ih => by_cases member : t ∈ a <;> simp [member] at ih ⊢ <;> omega
  simpa [extend,Nat.add_assoc] using congrArg (a.length + ·) (partition b)

/-- A physical score image retains the original IDs. Consumers read their
    own lane lists. A missing demanded word makes the return unavailable. -/
def materialize (ids : List Nat) (word : Nat → Word) := ids.map (fun t => (t,word t))

theorem lookup_word (ids : List Nat) (word : Nat → Word) (t : Nat) (wanted : t ∈ ids) :
    (materialize ids word).lookup t = some (word t) := by
  induction ids with
  | nil => simp at wanted
  | cons a rest ih =>
    by_cases eq : t = a
    · subst a; simp [materialize]
    · have tail := ih ((List.mem_cons.mp wanted).resolve_left eq)
      have miss : (t == a) = false := beq_eq_false_iff_ne.mpr eq
      simpa [materialize,List.lookup_cons,miss] using tail

def readRow (image : List (Nat × Word)) (width : Nat) (groups : List (List Nat)) : Option Int :=
  if groups.flatten.all (fun t => (image.lookup t).isSome) then
    some (wire (unpack (lanes width (fun _ => true) (fun t => (image.lookup t).getD 0) groups)))
  else none

/-- Instances of the same legal graph can have different masks, owners
    and state leases. Qualify the actual projection inputs and decoded
    weight words on the physical extent of this loaded projection. -/
structure SameOperands {h} (p : MaskedHead.Profile h) (producer client : MaskedHead.Row h) : Prop where
  binding : producer.binding = client.binding
  math : producer.math = client.math
  hidden : producer.input (MaskedHead.operand p) = client.input (MaskedHead.operand p)
  weights : ∀ a, a < p.rows*h → producer.physical a = client.physical a

/-- Interned producer value and physical view of the original command.
    Allocation lifetime and value revision can change independently. -/
structure ReadStamp where
  model : EngineRefinement.Binding
  domain : Nat
  producerVersion : Nat
  allocation : Nat
  generation : Nat
  offset : Nat
  columns : Nat
  hiddenPort : Nat
  scorePort : Nat
  weightView : Nat
  expression : Nat
  deriving DecidableEq

structure FrozenOperands (h : Nat) where
  input : Fin h → Word
  weight : Nat → Word
  math : MaskedHead.Arithmetic

/-- The loader and substrate qualify their operand bindings against the
    retained view. The same resolver stays valid until the original fence. -/
def BoundRead (p : MaskedHead.Profile h) (resolve : ReadStamp → Option (FrozenOperands h))
    (s : ReadStamp) (r : MaskedHead.Row h) : Prop :=
  r.binding = s.model ∧ s.model = p.binding ∧ s.columns = h ∧ s.hiddenPort = p.hiddenPort ∧
  s.scorePort = p.graph.head.id ∧ ∃ v, resolve s = some v ∧ r.math = v.math ∧
    r.input (MaskedHead.operand p) = v.input ∧ ∀ a, a < p.rows*h → r.physical a = v.weight a

theorem operands_of_stamp (p : MaskedHead.Profile h) (resolve : ReadStamp → Option (FrozenOperands h))
    (s : ReadStamp) (producer client : MaskedHead.Row h)
    (hp : BoundRead p resolve s producer) (hc : BoundRead p resolve s client) : SameOperands p producer client := by
  obtain ⟨pb,_,_,_,_,x,hx,pm,ph,pw⟩ := hp
  obtain ⟨cb,_,_,_,_,y,hy,cm,ch,cw⟩ := hc
  have eq := Option.some.inj (hx.symm.trans hy)
  subst y
  exact ⟨pb.trans cb.symm,pm.trans cm.symm,ph.trans ch.symm,fun a ha => (pw a ha).trans (cw a ha).symm⟩

theorem original_score {h} (p : MaskedHead.Profile h) (producer client : MaskedHead.Row h)
    (same : SameOperands p producer client) (t : Nat) (within : t < p.rows) :
    MaskedHead.physicalWord p producer t = MaskedHead.physicalWord p client t := by
  have eq : (fun i : Fin h => producer.physical (t*h+i.val)) = (fun i : Fin h => client.physical (t*h+i.val)) := by
    funext i
    have bound := Nat.mul_le_mul_right h (Nat.succ_le_of_lt within)
    rw [Nat.succ_mul] at bound
    exact same.weights _ (by have := i.isLt; omega)
  simp [MaskedHead.physicalWord,same.math,same.hidden,eq]

/-- Apply to every original row of an admitted cohort. The projected
    image is built once; mask partitioning, tie-breaking, eligible NaNs
    and signed row returns retain the source semantics of each consumer. -/
theorem row_refines {h} (p : MaskedHead.Profile h) (producer client : MaskedHead.Row h)
    (legal : MaskedHead.legal p = true) (loaded : MaskedHead.Loaded p client)
    (same : SameOperands p producer client) (fits : p.rows ≤ signBit)
    (ids : List Nat) (demand : ∀ t ∈ client.candidates, t ∈ ids)
    (groups : List (List Nat)) (partition : groups.flatten.Perm client.candidates) :
    readRow (materialize ids (MaskedHead.physicalWord p producer)) p.rows groups =
      some (wire (serial p.rows (MaskedHead.eligible p client) (MaskedHead.logicalWord p client) (List.range p.rows))) := by
  let image := materialize ids (MaskedHead.physicalWord p producer)
  have found (t : Nat) (ht : t ∈ groups.flatten) :
      image.lookup t = some (MaskedHead.physicalWord p client t) := by
    have hc := partition.mem_iff.mp ht
    have hin := List.mem_range.mp (List.mem_filter.mp (loaded.exactIds.mem_iff.mp hc)).1
    exact (lookup_word ids _ t (demand t hc)).trans (congrArg some (original_score p _ _ same t hin))
  have allFound : groups.flatten.all (fun t => (image.lookup t).isSome) = true :=
    List.all_eq_true.mpr fun t ht => by simp [found t ht]
  have keys : lanes p.rows (fun _ => true) (fun t => (image.lookup t).getD 0) groups =
      lanes p.rows (fun _ => true) (MaskedHead.physicalWord p client) groups := by
    unfold lanes
    rw [flattened,flattened]
    apply congrArg maximum
    apply List.map_congr_left
    intro t ht
    have word := found t ht
    by_cases inside : t < p.rows <;> by_cases valid : magnitude (MaskedHead.physicalWord p client t) ≤ infinity <;>
      simp [key,leaf,encode,word,inside,valid]
  change readRow image p.rows groups = _
  unfold readRow
  split
  · rw [keys,from_projection p client legal loaded fits groups partition]
  · contradiction

def demanded {h} : List (MaskedHead.Row h) → List Nat
  | [] => []
  | r :: rs => extend r.candidates (demanded rs)

theorem demand_exact {h} (p : MaskedHead.Profile h) (rows : List (MaskedHead.Row h))
    (loaded : ∀ r ∈ rows, MaskedHead.Loaded p r) :
    (demanded rows).Nodup ∧ ∀ t, t ∈ demanded rows ↔ ∃ r ∈ rows, t ∈ r.candidates := by
  induction rows with
  | nil => simp [demanded]
  | cons r rs ih =>
    obtain ⟨unique,union⟩ := ih (fun x hx => loaded x (List.mem_cons_of_mem _ hx))
    have head := (loaded r (by simp)).exactIds.nodup_iff.mpr (List.nodup_range.filter _)
    refine ⟨no_duplicate head unique,?_⟩
    intro t
    simp [demanded,covers,union]

private theorem returned_words (rows : List R) (read : R → Option Int) (refWord : R → Int)
    (ok : ∀ r ∈ rows, read r = some (refWord r)) : rows.mapM read = some (rows.map refWord) := by
  induction rows with
  | nil => rfl
  | cons r rs ih =>
    simp [ok r (by simp),ih (fun x hx => ok x (List.mem_cons_of_mem _ hx))]

/-- Tight in the raw-score query model. Two word images can agree on every
    materialized score and give different reference outcomes for a live row.
    A stronger weight- or domain-specific certificate can change this bound. -/
theorem missing_score (p : MaskedHead.Profile h) (rows : List (MaskedHead.Row h))
    (loaded : ∀ r ∈ rows, MaskedHead.Loaded p r) (issued : List Nat) (t : Nat)
    (wanted : t ∈ demanded rows) (missing : t ∉ issued) :
    ∃ (f g : Nat → Word), materialize issued f = materialize issued g ∧
      ∃ r ∈ rows, serial p.rows (MaskedHead.eligible p r) f (List.range p.rows) ≠
        serial p.rows (MaskedHead.eligible p r) g (List.range p.rows) := by
  obtain ⟨r,member,candidate⟩ := ((demand_exact p rows loaded).2 t).1 wanted
  obtain ⟨inRange,allowed⟩ := List.mem_filter.mp ((loaded r member).exactIds.mem_iff.mp candidate)
  obtain ⟨elsewhere,diff⟩ := unread_eligible p.rows _ _ t inRange (List.mem_range.mp inRange) allowed
  refine ⟨_,_,?_,r,member,diff⟩
  apply List.map_congr_left
  intro i hi
  exact congrArg (i,·) (elsewhere i (fun eq => missing (eq ▸ hi)))

/-- Freeze the logical owner table even when there are fewer raw scores
    than row/ID demands. Read an original logical ordinal from the complete
    signed result vector of this successful submission. -/
theorem cohort_return {h} (p : MaskedHead.Profile h) (producer : MaskedHead.Row h)
    (rows : List (MaskedHead.Row h)) (groups : MaskedHead.Row h → List (List Nat))
    (legal : MaskedHead.legal p = true) (fits : p.rows ≤ signBit)
    (loaded : ∀ r ∈ rows, MaskedHead.Loaded p r)
    (resolve : ReadStamp → Option (FrozenOperands h)) (stamp : ReadStamp)
    (source : BoundRead p resolve stamp producer) (clients : ∀ r ∈ rows, BoundRead p resolve stamp r)
    (partition : ∀ r ∈ rows, (groups r).flatten.Perm r.candidates)
    (i : Nat) (r : MaskedHead.Row h) (placed : rows[i]? = some r) :
    let image := materialize (demanded rows) (MaskedHead.physicalWord p producer)
    let results := rows.mapM (fun c => readRow image p.rows (groups c))
    results.bind (fun words => retain (rows.map MaskedHead.Row.owner) words i) =
      some (r.owner,serial p.rows (MaskedHead.eligible p r) (MaskedHead.logicalWord p r) (List.range p.rows)) := by
  intro image results
  let reference := fun c => serial p.rows (MaskedHead.eligible p c) (MaskedHead.logicalWord p c) (List.range p.rows)
  have exactIds := (demand_exact p rows loaded).2
  have each (c) (mem : c ∈ rows) : readRow image p.rows (groups c) = some (wire (reference c)) :=
    row_refines p producer c legal (loaded c mem) (operands_of_stamp p resolve stamp _ _ source (clients c mem))
      fits _ (fun t ht => (exactIds t).2 ⟨c,mem,ht⟩) _ (partition c mem)
  have vector : results = some (rows.map (fun c => wire (reference c))) := returned_words _ _ _ each
  have valid := (serial_fold fits (MaskedHead.eligible p r) (MaskedHead.logicalWord p r) (List.range p.rows)).1
  rw [vector]
  simp [retain,guard,List.getElem?_map,placed,wire_exact (reference r) valid,reference]

#print axioms cohort_return
#print axioms missing_score
#print axioms row_refines
#print axioms projections_saved
end SharedProjection
end Kontinuum.GreedyScoreReturn
