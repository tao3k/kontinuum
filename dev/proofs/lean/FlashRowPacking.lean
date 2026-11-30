-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CausalChunk

namespace Kontinuum.FlashRowPacking

/-- Immutable view for one selected query at one layer and KV head. The
    provider resolves the actual Q and all 16 K/V lanes at each frozen page. -/
structure Row where
  pos : Nat
  page : Nat → Nat

def active (r : Row) (b : Nat) : Option Nat :=
  if b ≤ r.pos / 16 then some (r.page b) else none

/-- Project the COW8 loop over distinct nonnegative slab IDs onto one active
    subgroup. An inactive subgroup contributes none. The all-equal shortcut
    performs the same single delivery to each matching subgroup. -/
def receive (target : Nat) (seen : List Nat) : List (Option Nat) → List Nat
  | [] => []
  | none :: rest => receive target seen rest
  | some p :: rest =>
    if p ∈ seen then receive target seen rest
    else (if p = target then [p] else []) ++ receive target (p :: seen) rest

theorem receive_once (t : Nat) (ids : List (Option Nat)) (seen : List Nat) :
    receive t seen ids = if t ∉ seen ∧ some t ∈ ids then [t] else [] := by
  induction ids generalizing seen with
  | nil => simp [receive]
  | cons p ps ih =>
    cases p with
    | none => simp [receive,ih]
    | some p =>
      by_cases same : p = t
      · subst p; by_cases used : t ∈ seen <;> simp [receive,ih,used]
      · by_cases used : p ∈ seen <;> simp [receive,ih,used,same,Ne.symm same]

structure Tile where
  block : Nat
  slab : Nat
  causalLanes : Nat
  deriving DecidableEq

def tile (r : Row) (b p : Nat) : Tile := ⟨b,p,min 16 (r.pos+1-16*b)⟩
def oneBlock (r : Row) (b : Nat) := ((active r b).toList).map (tile r b)
def groupBlock (rows : List Row) (r : Row) (b : Nat) :=
  match active r b with
  | none => []
  | some p => (receive p [] (rows.map fun x => active x b)).map (tile r b)

theorem same_block (rows : List Row) (r : Row) (hr : r ∈ rows) (b : Nat) :
    groupBlock rows r b = oneBlock r b := by
  cases h : active r b with
  | none => simp [groupBlock,oneBlock,h]
  | some p =>
    have mem : some p ∈ rows.map (fun x => active x b) := List.mem_map.mpr ⟨r,hr,h⟩
    simp [groupBlock,oneBlock,h,receive_once,mem]

/-- Both loader loops visit flat vector index i at (thread = i % threads,
    iteration = i / threads). The checked D=64,128 specializations use
    respectively 16 and 32 float4 vectors per token. -/
def loadIndex (threads i : Nat) := i % threads + threads*(i/threads)

def slabAddress (base stride layer kv innerDim kvHead flat component : Nat) (isValue : Bool) :=
  let vectors := innerDim/4
  base*stride + layer*(16*2*kv) + (flat/vectors)*(2*kv) + kvHead*innerDim +
    4*(flat%vectors) + component + (if isValue then kv else 0)

theorem load_coverage (threads bound i : Nat) (positive : 0 < threads) (within : i < bound) :
    i%threads < threads ∧ loadIndex threads i = i ∧ loadIndex threads i < bound ∧
      ∀ lane pass, lane < threads → lane+threads*pass = i → (lane,pass) = (i%threads,i/threads) := by
  have idx : loadIndex threads i = i := Nat.mod_add_div ..
  refine ⟨Nat.mod_lt _ positive,idx,by rwa [idx],?_⟩
  intro lane pass small eq
  rw [← eq]
  simp [Nat.add_mul_mod_self_left,Nat.mod_eq_of_lt small,Nat.add_mul_div_left _ _ positive,Nat.div_eq_of_lt small]

theorem same_loaded_word (base stride layer kv kvHead token vector component dim : Nat)
    (supported : dim = 64 ∨ dim = 128) (inTile : token < 16)
    (inWord : vector < dim/4) (inVector : component < 4) (isValue : Bool) :
    let i := dim/4*token+vector
    i < 16*(dim/4) ∧ 4*vector+component < dim ∧
    slabAddress base stride layer kv dim kvHead (loadIndex 256 i) component isValue =
      slabAddress base stride layer kv dim kvHead (loadIndex 32 i) component isValue ∧
    slabAddress base stride layer kv dim kvHead i component isValue =
      base*stride + layer*(16*2*kv) + token*(2*kv) + kvHead*dim + 4*vector + component + (if isValue then kv else 0) := by
  dsimp only
  have both (w n : Nat) : loadIndex w n = n := Nat.mod_add_div ..
  rw [both,both]
  rcases supported with rfl | rfl <;>
    simp [slabAddress,Nat.mul_add_div,Nat.div_eq_of_lt inWord,Nat.mod_eq_of_lt inWord] at * <;> omega

/-- In increasing logical block order, split s sees s,s+8,... . The
    threadgroup horizon comes from its longest row. One-row ends locally. -/
def walk (f : Nat → List Tile) (endBlock s : Nat) : List Tile :=
  (List.range (endBlock+1)).flatMap fun b => if b % 8 = s then f b else []

theorem same_split (rows : List Row) (r : Row) (hr : r ∈ rows) (extra s : Nat) :
    walk (groupBlock rows r) (r.pos / 16 + extra) s = walk (oneBlock r) (r.pos / 16) s := by
  have per := funext (same_block rows r hr)
  rw [per]
  induction extra with
  | zero => rfl
  | succ n ih =>
    have off : active r (r.pos/16+n+1) = none := by simp [active]; omega
    simp only [walk] at ih ⊢
    rw [List.range_succ (n := r.pos/16 + (n+1)),List.flatMap_append]
    simpa [← Nat.add_assoc,oneBlock,off] using ih

/-- The single-row kernel skips the O store for an empty split. The merge
    tests sum > 0 before reading O. Only observed partials enter its fold. -/
structure Partial (W : Type) where
  maxWord : W
  sumWord : W
  output : W

def observe (positive : W → Bool) (p : Partial W) : Option (W × W × W) :=
  if positive p.sumWord then some (p.maxWord,p.sumWord,p.output) else none

theorem inactive_ignored (pos : W → Bool) (m z x y : W) (inactive : pos z = false) :
    observe pos ⟨m,z,x⟩ = observe pos ⟨m,z,y⟩ := by simp [observe,inactive]

structure MergeMath (W : Type) where
  minusMax : W
  zero : W
  positive : W → Bool
  above : W → W → Bool
  expDiff : W → W → W
  -- Ordered acc + value * scale, with the qualified contraction policy.
  addScaled : W → W → W → W
  divide : W → W → W

/-- One output lane. The other channels have the identical observed split
    indices. Each active split is visited in increasing order in both passes. -/
def merge (m : MergeMath W) (xs : List (Option (W × W × W))) :=
  let hi := xs.foldl (fun best p => match p with
    | some (mx,_,_) => if m.above mx best then mx else best
    | none => best) m.minusMax
  let totals := xs.foldl (fun (v : W × W) p => match p with
    | none => v
    | some (mx,total,out) =>
      let scale := m.expDiff mx hi
      (m.addScaled v.1 total scale,m.addScaled v.2 out scale)) (m.zero,m.zero)
  m.divide totals.2 totals.1

def emitSplit (m : MergeMath W) (update : Partial W → Tile → Partial W) (stale : W)
    (tiles : List Tile) :=
  observe m.positive (if tiles.isEmpty then ⟨m.minusMax,m.zero,stale⟩
    else tiles.foldl update ⟨m.minusMax,m.zero,m.zero⟩)

def outputWord (m : MergeMath W) (update : Partial W → Tile → Partial W)
    (scratch : Nat → W) (events : Nat → List Tile) :=
  merge m ((List.range 8).map fun s => emitSplit m update (scratch s) (events s))

/-- A Math/target binding qualifies the shared slab helper. The two paths
    may leave different output words behind zero-mass split records. -/
theorem compact_attention (rows : List Row) (r : Row) (hr : r ∈ rows) (extra : Nat)
    (m : MergeMath W) (empty : m.positive m.zero = false)
    (update : Partial W → Tile → Partial W) (oldScratch newScratch : Nat → W) :
    outputWord m update oldScratch (walk (groupBlock rows r) (r.pos/16+extra)) =
      outputWord m update newScratch (walk (oneBlock r) (r.pos/16)) := by
  apply congrArg (merge m)
  apply List.map_congr_left
  intro s _
  rw [same_split rows r hr]
  unfold emitSplit
  split
  · exact inactive_ignored _ _ _ _ _ empty
  · rfl

def view (table : CausalChunk.Cell → Nat → Nat) (x : CausalChunk.Row H) : Row := ⟨x.1.2,table x.1⟩

/-- Compose a qualified full-width provider with the mixed final-layer law.
    Qualify every observed channel of the original grouped attention against
    the causal reference. The candidate inherits that refinement when it
    gathers the same Q, frozen pages and per-tile arithmetic. -/
theorem selected_tail (l : CausalChunk.Layer H K) (xs : List (CausalChunk.Row H))
    (order : CausalChunk.Causal (xs.map Prod.fst)) (want : CausalChunk.Cell → Bool)
    (table : CausalChunk.Cell → Nat → Nat) (extra : CausalChunk.Row H → Nat)
    (channels : Nat) (math : MergeMath W) (zero : math.positive math.zero = false)
    (step : CausalChunk.Row H → Nat → Partial W → Tile → Partial W)
    (oldBuf newBuf : CausalChunk.Row H → Nat → Nat → W) (rest : CausalChunk.Row H → List W → H)
    (original : ∀ x ∈ xs, CausalChunk.finish l (CausalChunk.scatter l xs l.mem) x =
      (x.1,rest x ((List.range channels).map fun c => outputWord math (step x c) (oldBuf x c)
        (walk (groupBlock (xs.map (view table)) (view table x)) (x.1.2/16+extra x))))) :
    (CausalChunk.scatter l xs l.mem,(xs.filter fun x => want x.1).map fun x =>
      (x.1,rest x ((List.range channels).map fun c => outputWord math (step x c) (newBuf x c)
        (walk (oneBlock (view table x)) (x.1.2/16))))) =
      let (mem,rows) := CausalChunk.scan (CausalChunk.serialOne l) l.mem xs
      (mem,rows.filter fun x => want x.1) := by
  refine Eq.trans ?_ (CausalChunk.selected_layer l want xs order)
  unfold CausalChunk.batch
  apply congrArg (Prod.mk _)
  apply List.map_congr_left
  intro x retained
  have member := (List.mem_filter.mp retained).1
  rw [original x member]
  apply congrArg (Prod.mk x.1)
  apply congrArg (rest x)
  apply List.map_congr_left
  intro c _
  exact (compact_attention _ (view table x) (List.mem_map_of_mem member) _ math zero _ _ _).symm

/-- Sufficient input-side condition for a masked MMA lowering. Materialize
    a canonical inactive word before arithmetic. Qualifying its agreement
    with the causal reference, including signed zeros, is a separate law. -/
def safeTile (z : W) (visible : Nat) (load : Nat → W) :=
  (List.range 16).map fun lane => if lane < visible then load lane else z

theorem padding_independent (z : W) (n : Nat) (a b : Nat → W)
    (same : ∀ i, i < 16 → i < n → a i = b i) : safeTile z n a = safeTile z n b := by
  apply List.map_congr_left
  intro i hi
  by_cases vis : i < n <;> simp [vis,same i (List.mem_range.mp hi)]

-- A masked score can be zero while a stale, physically loaded V is nonfinite.
#guard ((0 : Float32) * ((0 : Float32) / 0)).isNaN
#guard !((0 : Float32) * (2 : Float32)).isNaN

/-- Count slab-to-threadgroup stagings per logical block. All earlier A rows
    use the same table and are covered by A's final row. Distinctness is scoped
    to one logical block, one COW8 group, one layer and one KV head. -/
def groupedCount : Option Nat → Option Nat → Nat
  | some b,some a => if b = a then 1 else 2
  | some _,none | none,some _ => 1
  | none,none => 0

def singleCount (b a : Option Nat) := b.toList.length + a.toList.length
def overlap (b a : Option Nat) := if b.isSome ∧ b = a then 1 else 0

/-- Dropping intermediate A queries cannot remove a distinct COW8 slab
    when the retained last A query uses the same published prefix map. -/
theorem same_staged_pages (b last : Row) (earlier : List Row) (blockId p : Nat)
    (covered : ∀ q ∈ earlier, q.pos ≤ last.pos ∧
      ∀ i, i ≤ q.pos/16 → q.page i = last.page i) :
    (∃ q ∈ b :: (earlier ++ [last]), active q blockId = some p) ↔
      (active b blockId = some p ∨ active last blockId = some p) := by
  constructor
  · rintro ⟨q,mem,hit⟩
    simp at mem
    rcases mem with rfl | mid | rfl
    · exact Or.inl hit
    · obtain ⟨shorter,shared⟩ := covered q mid
      by_cases on : blockId ≤ q.pos/16
      · have onLast : blockId ≤ last.pos/16 := by omega
        simpa [active,on,onLast,shared _ on] using (Or.inr hit : active b blockId = some p ∨ active q blockId = some p)
      · simp [active,on] at hit
    · exact Or.inr hit
  · rintro (hit|hit)
    · exact ⟨b,by simp,hit⟩
    · exact ⟨last,by simp,hit⟩

theorem per_block_cost (b a : Option Nat) :
    singleCount b a = groupedCount b a + overlap b a := by
  cases b <;> cases a <;> simp [singleCount,groupedCount,overlap] <;> split <;> simp_all

theorem all_blocks_cost (blocks : List (Option Nat × Option Nat)) :
    (blocks.map fun p => singleCount p.1 p.2).sum =
      (blocks.map fun p => groupedCount p.1 p.2).sum + (blocks.map fun p => overlap p.1 p.2).sum := by
  induction blocks with
  | nil => rfl
  | cons pair pairs ih =>
    rcases pair with ⟨b,a⟩
    simp only [List.map_cons,List.sum_cons]
    rw [per_block_cost,ih]
    omega

#print axioms compact_attention
#print axioms selected_tail
#print axioms all_blocks_cost
end Kontinuum.FlashRowPacking
