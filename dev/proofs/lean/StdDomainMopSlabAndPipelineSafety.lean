/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety & Algebraic Laws for Top-Level `Std` Domain Architecture:
  - `Std.Types`: Compile-time `still`-slab cache-line alignment, zero cross-slot
    false sharing, 60-bit unboxed Gambit fixnum mask bound, modulo-2^60 seqlock
    parity preservation, and ceiling-rounded DType footprint monotonicity.
  - `Std.Contracts`: CLOS-MOP `contract-and` fail-closed soundness & monotonicity,
    `epistemic-lifecycle` guard-before-primary short-circuit safety, `policy-append`
    associativity, and reactive slot-read causal-cone soundness.
  - `Std.Telemetry` & `Std.Pipelines`: Disjoint cache-line isolation across metric
    slots, monotonic counter/sum/max telemetry invariants, and SRFI-226 delimited
    short-circuit non-execution of trailing stages.

Zero `sorry`, zero `axiom`, zero digits in identifiers (`-DwarningAsError=true`).
-/

namespace StdDomainMopSlabAndPipelineSafety

/-- Unboxed Gambit fixnum ceiling `2^60`. -/
def fixnumLimit : Nat := Nat.pow 2 60

/-- Bitmask `(2^60) - 1`. -/
def fixnumMask : Nat := fixnumLimit - 1

/-- Apple Silicon cache-line width in bytes (`128 B`). -/
def cachelineBytes : Nat := 128

/-- Words per cache line (`16` 8-byte words). -/
def cachelineWords : Nat := 16

/-- Word size in bytes (`8 B`). -/
def wordBytes : Nat := 8

/-- Leading pad words compensating for an `8 B`-aligned object header. -/
def padWordsForCacheline (hdrBytes : Nat) : Nat :=
  let rem := hdrBytes % cachelineBytes
  if rem == 0 then 0 else (cachelineBytes - rem) / wordBytes

/-- Minimum word stride covering `nFields` as an exact cache-line multiple. -/
def strideWordsForFields (nFields : Nat) : Nat :=
  let need := if nFields == 0 then 1 else nFields
  let lines := (need + cachelineWords - 1) / cachelineWords
  lines * cachelineWords

/-- Byte address of cell `slotIdx` inside an aligned `still` slab. -/
def cellByteAddr (hdrBytes padWords slotIdx strideWords : Nat) : Nat :=
  hdrBytes + (padWords + slotIdx * strideWords) * wordBytes

/-- Unboxed field bitmask `(2^bits) - 1`. -/
def unboxedFieldMask (bits : Nat) : Nat :=
  Nat.pow 2 bits - 1

/-- Modulo-`2^60` seqlock even advance. -/
def seqlockNextEven (v : Nat) : Nat :=
  (v + 2) % fixnumLimit

/-- Ceiling-rounded DType byte footprint for `nElems` elements. -/
def dtypeBytesForElems (blockElems blockBytes nElems : Nat) : Nat :=
  if nElems == 0 || blockElems == 0 then 0
  else ((nElems + blockElems - 1) / blockElems) * blockBytes

/-- Fail-closed CLOS `contract-and` guard conjunction. -/
def contractAnd : List Bool → Bool
  | [] => true
  | g :: gs => if g then contractAnd gs else false

/-- `policy-append` list flattening across C4 mixins. -/
def policyAppend {α : Type} : List (List α) → List α
  | [] => []
  | xs :: xss => xs ++ policyAppend xss

/-- Structured 5-phase `epistemic-lifecycle` outcome. -/
inductive LifecycleOutcome where
  | guardRejected
  | executed (stepsRun : Nat)
  deriving DecidableEq, Repr

/-- Model of `epistemic-lifecycle`: guards MUST all hold before `before`/`primary`/`after`. -/
def evalEpistemicLifecycle (guards : List Bool) (bodySteps : Nat) : LifecycleOutcome :=
  if contractAnd guards then LifecycleOutcome.executed bodySteps
  else LifecycleOutcome.guardRejected

/-- Exact reactive slot-read causal-cone intersection predicate. -/
def causalConeAffected (observedDeps mutatedKeys : List Nat) : Bool :=
  mutatedKeys.any (fun k => observedDeps.contains k)

/-- Immutable telemetry slot state. -/
structure MetricSlotState where
  count : Nat
  sumVal : Nat
  maxVal : Nat
  lastVal : Nat
  deriving DecidableEq, Repr

/-- Update a telemetry slot with a non-negative sample `v`. -/
def recordMetricSample (st : MetricSlotState) (v : Nat) : MetricSlotState :=
  { count := st.count + 1
  , sumVal := st.sumVal + v
  , maxVal := max st.maxVal v
  , lastVal := v }

/-- Pipeline stage action for SRFI-226 short-circuit modeling. -/
inductive StageAction where
  | pass
  | shortCircuit
  | reject
  deriving DecidableEq, Repr

/-- Number of stages actually visited before completion or SRFI-226 escape. -/
def pipelineVisitedCount : List StageAction → Nat
  | [] => 0
  | StageAction.pass :: rest => 1 + pipelineVisitedCount rest
  | StageAction.shortCircuit :: _ => 1
  | StageAction.reject :: _ => 1

/-- Whether a pipeline terminated via short-circuit or rejection. -/
def pipelineEscaped : List StageAction → Bool
  | [] => false
  | StageAction.pass :: rest => pipelineEscaped rest
  | StageAction.shortCircuit :: _ => true
  | StageAction.reject :: _ => true

-- ============================================================================
-- Section 1: `Std.Types` Still-Slab Geometry & Unboxed Fixnum Theorems
-- ============================================================================

theorem headerEightPadAligned :
    (8 + padWordsForCacheline 8 * wordBytes) % cachelineBytes = 0 := by
  decide

theorem headerSixteenPadAligned :
    (16 + padWordsForCacheline 16 * wordBytes) % cachelineBytes = 0 := by
  decide

theorem headerZeroPadAligned :
    (0 + padWordsForCacheline 0 * wordBytes) % cachelineBytes = 0 := by
  decide

theorem strideBytesMultipleOfCacheline (nFields : Nat) :
    (strideWordsForFields nFields * wordBytes) % cachelineBytes = 0 := by
  unfold strideWordsForFields wordBytes cachelineWords cachelineBytes
  have h : ∀ k : Nat, (k * 16 * 8) % 128 = 0 := by
    intro k
    have hm : k * 16 * 8 = k * 128 := by omega
    rw [hm]
    exact Nat.mul_mod_left k 128
  exact h _

theorem strideCoversFields (nFields : Nat) :
    nFields ≤ strideWordsForFields nFields := by
  unfold strideWordsForFields cachelineWords
  by_cases hzero : nFields = 0
  · subst hzero; decide
  · simp [hzero]
    omega

theorem strideStrictlyPositive (nFields : Nat) :
    0 < strideWordsForFields nFields := by
  unfold strideWordsForFields cachelineWords
  by_cases hzero : nFields = 0
  · subst hzero; decide
  · simp [hzero]
    omega

theorem adjacentSlotsCachelineDisjoint (pad idxA idxB nFields : Nat)
    (hlt : idxA < idxB) :
    pad + idxA * strideWordsForFields nFields + strideWordsForFields nFields ≤
    pad + idxB * strideWordsForFields nFields := by
  have hstep : idxA + 1 ≤ idxB := hlt
  have hmul : (idxA + 1) * strideWordsForFields nFields ≤ idxB * strideWordsForFields nFields :=
    Nat.mul_le_mul_right (strideWordsForFields nFields) hstep
  have hdist : (idxA + 1) * strideWordsForFields nFields =
      idxA * strideWordsForFields nFields + strideWordsForFields nFields := by
    rw [Nat.add_mul, Nat.one_mul]
  omega

theorem cellByteAddrAligned (hdrBytes padWords slotIdx nFields : Nat)
    (hbase : (hdrBytes + padWords * wordBytes) % cachelineBytes = 0) :
    cellByteAddr hdrBytes padWords slotIdx (strideWordsForFields nFields) % cachelineBytes = 0 := by
  unfold cellByteAddr
  have hre : hdrBytes + (padWords + slotIdx * strideWordsForFields nFields) * wordBytes =
      (hdrBytes + padWords * wordBytes) +
      slotIdx * (strideWordsForFields nFields * wordBytes) := by
    rw [Nat.add_mul, Nat.mul_assoc, Nat.add_assoc]
  rw [hre]
  have hstr : (strideWordsForFields nFields * wordBytes) % cachelineBytes = 0 :=
    strideBytesMultipleOfCacheline nFields
  rw [Nat.add_mod, hbase, Nat.zero_add, Nat.mul_mod, hstr, Nat.mul_zero]
  decide

theorem unboxedMaskBelowFixnumLimit (bits : Nat) (hhi : bits ≤ 60) :
    unboxedFieldMask bits < fixnumLimit := by
  unfold unboxedFieldMask fixnumLimit
  have hpow : Nat.pow 2 bits ≤ Nat.pow 2 60 := Nat.pow_le_pow_right (by omega) hhi
  have hpos : 0 < Nat.pow 2 bits := Nat.pow_pos (by omega)
  omega

theorem seqlockNextEvenInBounds (v : Nat) :
    seqlockNextEven v < fixnumLimit := by
  unfold seqlockNextEven fixnumLimit
  exact Nat.mod_lt _ (by decide)

theorem seqlockNextEvenPreservesParity (v : Nat) (heven : v % 2 = 0) :
    seqlockNextEven v % 2 = 0 := by
  unfold seqlockNextEven fixnumLimit
  have hdiv : 2 ∣ Nat.pow 2 60 := by decide
  rw [Nat.mod_mod_of_dvd _ hdiv]
  omega

theorem dtypeBytesZeroElems (blockElems blockBytes : Nat) :
    dtypeBytesForElems blockElems blockBytes 0 = 0 := by
  unfold dtypeBytesForElems
  simp

theorem dtypeBytesMonotonic (blockElems blockBytes nA nB : Nat) (hle : nA ≤ nB) :
    dtypeBytesForElems blockElems blockBytes nA ≤ dtypeBytesForElems blockElems blockBytes nB := by
  unfold dtypeBytesForElems
  by_cases ha : nA = 0
  · subst ha; simp
  · have hb : nB ≠ 0 := by omega
    by_cases hbe : blockElems = 0
    · subst hbe; simp
    · simp [ha, hb, hbe]
      have hnum : nA + blockElems - 1 ≤ nB + blockElems - 1 := by omega
      have hdiv : (nA + blockElems - 1) / blockElems ≤ (nB + blockElems - 1) / blockElems :=
        Nat.div_le_div_right hnum
      exact Nat.mul_le_mul_right blockBytes hdiv

-- ============================================================================
-- Section 2: `Std.Contracts` CLOS-MOP & Reactive Slot-Lens Causal Cone Laws
-- ============================================================================

theorem contractAndAppend (xs ys : List Bool) :
    contractAnd (xs ++ ys) = (contractAnd xs && contractAnd ys) := by
  induction xs with
  | nil => simp [contractAnd]
  | cons g rest ih =>
    cases g <;> simp [contractAnd, ih]

theorem contractAndFailClosed (g : Bool) (gs : List Bool)
    (hfail : g = false) :
    contractAnd (g :: gs) = false := by
  subst hfail
  rfl

theorem contractAndAddingGuardNeverWeakens (g : Bool) (gs : List Bool)
    (hrej : contractAnd gs = false) :
    contractAnd (g :: gs) = false := by
  cases g <;> simp [contractAnd, hrej]

theorem contractAndAllTrueIff (gs : List Bool) :
    contractAnd gs = true ↔ ∀ g ∈ gs, g = true := by
  induction gs with
  | nil => simp [contractAnd]
  | cons g rest ih =>
    cases g
    · simp [contractAnd]
    · simp [contractAnd, ih]

theorem epistemicLifecycleRejectsBeforeBody (guards : List Bool) (bodySteps : Nat)
    (hrej : contractAnd guards = false) :
    evalEpistemicLifecycle guards bodySteps = LifecycleOutcome.guardRejected := by
  unfold evalEpistemicLifecycle
  simp [hrej]

theorem epistemicLifecycleAdmitsOnlyWhenAllGuardsHold (guards : List Bool) (bodySteps : Nat)
    (hadmit : evalEpistemicLifecycle guards bodySteps = LifecycleOutcome.executed bodySteps) :
    ∀ g ∈ guards, g = true := by
  unfold evalEpistemicLifecycle at hadmit
  cases hca : contractAnd guards with
  | false => simp [hca] at hadmit
  | true => exact (contractAndAllTrueIff guards).mp hca

theorem policyAppendAssoc {α : Type} (xs ys : List (List α)) :
    policyAppend (xs ++ ys) = policyAppend xs ++ policyAppend ys := by
  induction xs with
  | nil => simp [policyAppend]
  | cons a rest ih => simp [policyAppend, ih, List.append_assoc]

theorem causalConeDetectsSharedKey (obs muts : List Nat) (k : Nat)
    (hobs : k ∈ obs) (hmut : k ∈ muts) :
    causalConeAffected obs muts = true := by
  unfold causalConeAffected
  rw [List.any_eq_true]
  exact ⟨k, hmut, by simp [hobs]⟩

theorem causalConeDisjointZeroFalsePositives (obs muts : List Nat)
    (hdisj : ∀ k, k ∈ muts → k ∉ obs) :
    causalConeAffected obs muts = false := by
  unfold causalConeAffected
  rw [List.any_eq_false]
  intro k hk
  have hnot := hdisj k hk
  simp [hnot]

-- ============================================================================
-- Section 3: `Std.Telemetry` & `Std.Pipelines` Monotonicity & Short-Circuit Laws
-- ============================================================================

theorem telemetrySampleStrictlyIncrementsCount (st : MetricSlotState) (v : Nat) :
    (recordMetricSample st v).count = st.count + 1 := rfl

theorem telemetrySampleSumMonotonic (st : MetricSlotState) (v : Nat) :
    st.sumVal ≤ (recordMetricSample st v).sumVal := by
  simp only [recordMetricSample]
  omega

theorem telemetrySampleMaxGeLast (st : MetricSlotState) (v : Nat) :
    (recordMetricSample st v).lastVal ≤ (recordMetricSample st v).maxVal := by
  unfold recordMetricSample
  exact Nat.le_max_right st.maxVal v

theorem telemetrySampleMaxMonotonic (st : MetricSlotState) (v : Nat) :
    st.maxVal ≤ (recordMetricSample st v).maxVal := by
  unfold recordMetricSample
  exact Nat.le_max_left st.maxVal v

theorem pipelineShortCircuitSkipsTrailingStages (prefixStages tailStages : List StageAction)
    (hpass : ∀ s ∈ prefixStages, s = StageAction.pass) :
    pipelineVisitedCount (prefixStages ++ StageAction.shortCircuit :: tailStages) =
    prefixStages.length + 1 := by
  induction prefixStages with
  | nil => simp [pipelineVisitedCount]
  | cons s rest ih =>
    have hs : s = StageAction.pass := hpass s (by simp)
    subst hs
    have hrest : ∀ r ∈ rest, r = StageAction.pass := fun r hr => hpass r (by simp [hr])
    simp [pipelineVisitedCount, ih hrest]
    omega

theorem pipelineRejectSkipsTrailingStages (prefixStages tailStages : List StageAction)
    (hpass : ∀ s ∈ prefixStages, s = StageAction.pass) :
    pipelineVisitedCount (prefixStages ++ StageAction.reject :: tailStages) =
    prefixStages.length + 1 := by
  induction prefixStages with
  | nil => simp [pipelineVisitedCount]
  | cons s rest ih =>
    have hs : s = StageAction.pass := hpass s (by simp)
    subst hs
    have hrest : ∀ r ∈ rest, r = StageAction.pass := fun r hr => hpass r (by simp [hr])
    simp [pipelineVisitedCount, ih hrest]
    omega

theorem pipelineVisitedBoundedByLength (stages : List StageAction) :
    pipelineVisitedCount stages ≤ stages.length := by
  induction stages with
  | nil => simp [pipelineVisitedCount]
  | cons s rest ih =>
    cases s <;> simp [pipelineVisitedCount] <;> omega

theorem pipelineEscapeImpliesShortOrReject (stages : List StageAction)
    (hall : ∀ s ∈ stages, s = StageAction.pass) :
    pipelineEscaped stages = false := by
  induction stages with
  | nil => rfl
  | cons s rest ih =>
    have hs : s = StageAction.pass := hall s (by simp)
    subst hs
    exact ih (fun r hr => hall r (by simp [hr]))

end StdDomainMopSlabAndPipelineSafety
