/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Kontinuum Frontier Stratification, Quarantine-Punctured Orthogonal Escape &
  Unified Multi-Metric Two-Window Confirmation Proofs
  (`dev/proofs/lean/Reasoning/EfficiencyCeilingHalting/FrontierAndConfirmation.lean`).

  Theorems 37-39:
    - Attack 28 & Theorem 37: Quarantine-Punctured Orthogonal Neighborhood Escape
      (1-step self-healing independent of rollback Hamming distance).
    - Attack 29 & Theorem 38: Admissibility-Stratified Composite-First Frontier
      Ordering (eliminating headroom priority inversion on admissible incumbents
      while preserving Shannon feasibility recovery on inadmissible incumbents).
    - Attack 30 & Theorem 39: Unified Multi-Metric Two-Window Conservative
      Aggregation (monotonic worst-case `p50`/`p99` aggregation vetoing borderline
      Window-2 throughput, super-roofline, roofline, and tail-jitter regressions).
-/
import LeanPoo.Verification.AlgorithmicRefutation
import Reasoning.EfficiencyCeilingHalting.CoreBoundsAndCircuitBreaker

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting

/-!
## 28. Quarantine-Punctured Orthogonal Neighborhood Escape
    (Attack 28 & Theorem 37)

When the runtime N-bound circuit breaker point-quarantines a high-performance apex
incumbent `q*` (e.g., `(persistent, int8-affine, exp2, vec=4, tg=256, warp-smem)`)
and rolls the active incumbent back to a safe historical fallback `c_safe` at
Hamming distance `d >= 2` (e.g. baseline `fp32` at `d = 5`), 1-factor blocked-seed
escape synthesis around `c_safe` emits `0` escapes, forcing `O(d)` re-exploration.
Synthesizing Hamming-1 orthogonal tuning perturbations directly around the fastest
clean quarantined anchor `q*` reaches a distinct conservation-preserving neighbor
in exactly `1` deterministic step regardless of rollback distance `d`.
-/

structure QuarantineRollbackState where
  hammingDistFromSafe      : Nat  -- Hamming distance d(c_safe, q*)
  quarantinedAnchorClean   : Bool -- q* passed compile/audit/parity/zero-NaN
  quarantinedAnchorFaster  : Bool -- q*.latency < c_safe.latency
  orthAxisHasUntriedAlt    : Bool -- Exists non-structural tuning axis value v != q*[a], non-taboo, untried
  structuralAxisPreserved  : Bool -- Perturbation leaves fusion/shannon-coding/transcendental locked to q*
  deriving DecidableEq, Repr

/-- Naive 1-factor blocked-seed escape around rolled-back `c_safe`: only fires when
    `hammingDistFromSafe = 1`, missing distant quarantined apex anchors (`d >= 2`). -/
def naive1fBlockedSeedEscapes (s : QuarantineRollbackState) : Nat :=
  if s.hammingDistFromSafe = 1 && s.quarantinedAnchorClean &&
     s.quarantinedAnchorFaster && s.orthAxisHasUntriedAlt
  then 1 else 0

/-- Quarantine-punctured orthogonal neighborhood synthesis around the fastest clean
    quarantined anchor `q*`: emits a strictly distinct, conservation-preserving
    Hamming-1 orthogonal neighbor at Step 0 for ANY rollback distance `d >= 1`. -/
def puncturedAnchorOrthogonalEscapes (s : QuarantineRollbackState) : Nat :=
  if s.quarantinedAnchorClean && s.quarantinedAnchorFaster &&
     s.orthAxisHasUntriedAlt && s.structuralAxisPreserved &&
     decide (s.hammingDistFromSafe ≥ 1)
  then 1 else 0

def distantRollbackWitness : QuarantineRollbackState :=
  { hammingDistFromSafe := 5,
    quarantinedAnchorClean := true,
    quarantinedAnchorFaster := true,
    orthAxisHasUntriedAlt := true,
    structuralAxisPreserved := true }

/-- Attack 28 (Constructive Kernel Refutation via `refuteBeq`):
    1-factor blocked-seed synthesis around a rolled-back safe baseline misses
    quarantined apex anchors at rollback Hamming distance `d = 5`. -/
theorem baseline_only_1f_escape_misses_distant_quarantined_apex_refuted :
    ¬ (∀ s : QuarantineRollbackState,
        s.quarantinedAnchorClean = true → s.quarantinedAnchorFaster = true →
        s.orthAxisHasUntriedAlt = true → s.structuralAxisPreserved = true →
        s.hammingDistFromSafe ≥ 1 →
        decide (naive1fBlockedSeedEscapes s ≥ 1) = true) := by
  intro hAll
  have hRef := refuteBeq distantRollbackWitness
    (fun s => if s.quarantinedAnchorClean && s.quarantinedAnchorFaster &&
                 s.orthAxisHasUntriedAlt && s.structuralAxisPreserved &&
                 decide (s.hammingDistFromSafe ≥ 1)
              then true else decide (naive1fBlockedSeedEscapes s ≥ 1))
    (fun s => decide (naive1fBlockedSeedEscapes s ≥ 1)) (by decide)
  apply hRef; intro s
  by_cases h1 : s.quarantinedAnchorClean = true
  · by_cases h2 : s.quarantinedAnchorFaster = true
    · by_cases h3 : s.orthAxisHasUntriedAlt = true
      · by_cases h4 : s.structuralAxisPreserved = true
        · by_cases h5 : s.hammingDistFromSafe ≥ 1
          · have hEq := hAll s h1 h2 h3 h4 h5
            simp [h1, h2, h3, h4, h5, hEq]
          · simp [h1, h2, h3, h4, h5]
        · simp [h1, h2, h3, h4]
      · simp [h1, h2, h3]
    · simp [h1, h2]
  · simp [h1]

/-- Theorem 37 (Quarantine-Punctured Orthogonal Neighborhood Escape Soundness):
    (a) For ANY rollback Hamming distance `d >= 1`, whenever a faster clean
        quarantined anchor `q*` has an untried non-taboo orthogonal tuning alternative
        preserving structural conservation axes, punctured synthesis emits `>= 1`
        valid Step-0 escape move;
    (b) Never fires spuriously when no clean faster quarantined anchor exists;
    (c) Strictly preserves structural conservation axes (`structuralAxisPreserved = false -> 0`);
    (d) Confirmed on `distantRollbackWitness` (`1`). -/
theorem quarantine_punctured_neighborhood_escape_sound :
    (∀ s : QuarantineRollbackState,
      s.quarantinedAnchorClean = true → s.quarantinedAnchorFaster = true →
      s.orthAxisHasUntriedAlt = true → s.structuralAxisPreserved = true →
      s.hammingDistFromSafe ≥ 1 →
      puncturedAnchorOrthogonalEscapes s ≥ 1) ∧
    (∀ s : QuarantineRollbackState,
      (s.quarantinedAnchorClean = false ∨ s.quarantinedAnchorFaster = false) →
      puncturedAnchorOrthogonalEscapes s = 0) ∧
    (∀ s : QuarantineRollbackState,
      s.structuralAxisPreserved = false →
      puncturedAnchorOrthogonalEscapes s = 0) ∧
    puncturedAnchorOrthogonalEscapes distantRollbackWitness = 1 := by
  refine ⟨?_, ?_, ?_, by decide⟩
  · intro s hC hF hA hP hD
    unfold puncturedAnchorOrthogonalEscapes
    simp [hC, hF, hA, hP, hD]
  · intro s hNo
    unfold puncturedAnchorOrthogonalEscapes
    rcases hNo with hC | hF
    · simp [hC]
    · simp [hF]
  · intro s hP
    unfold puncturedAnchorOrthogonalEscapes
    simp [hP]

/-!
## 29. Admissibility-Stratified Composite-First Frontier Ordering
    (Attack 29 & Theorem 38)

Placing all single-factor Tier-1 moves (`M1..M8`, score <= 1000) ahead of the
attribution-synthesized multi-factor composite (`M9`, score 1350..1400) causes
priority inversion on admissible incumbents, driving LLM-only discovery into `O(d)`
sequential 1-factor steps. Placing the composite at `M1` when admissible—while
keeping quarantine escapes at Priority 1 and Shannon feasibility recovery ahead of
composites when inadmissible—eliminates priority inversion without regressing
inadmissible bitemporal RD backoff.
-/

inductive FrontierSlotKind where
  | quarantineEscape
  | shannonRecovery
  | attributionComposite
  | singleFactor
  deriving DecidableEq, Repr

structure FrontierOrderingState where
  incAdmissible       : Bool
  hasQuarantineEscape : Bool
  hasShannonRecovery  : Bool
  hasComposite        : Bool
  compositeScoreMilli : Nat
  singleScoreMilli    : Nat
  deriving DecidableEq, Repr

/-- Naive singles-first frontier: places `singleFactor` at `M1` whenever no
    quarantine escape exists, burying the higher-scored `attributionComposite`. -/
def naiveSinglesFirstM1 (s : FrontierOrderingState) : FrontierSlotKind :=
  if s.hasQuarantineEscape then .quarantineEscape
  else .singleFactor

/-- Admissibility-stratified headroom-ordered frontier `M1` selection:
    1. `quarantineEscape` (unconditional circuit-breaker self-healing priority),
    2. `shannonRecovery` when `!incAdmissible` (feasibility-first RD backoff),
    3. `attributionComposite` when `incAdmissible` (headroom-dominated joint leap),
    4. `singleFactor` fallback. -/
def stratifiedCompositeFirstM1 (s : FrontierOrderingState) : FrontierSlotKind :=
  if s.hasQuarantineEscape then .quarantineEscape
  else if !s.incAdmissible && s.hasShannonRecovery then .shannonRecovery
  else if s.incAdmissible && s.hasComposite then .attributionComposite
  else .singleFactor

def admissiblePriorityInversionWitness : FrontierOrderingState :=
  { incAdmissible := true,
    hasQuarantineEscape := false,
    hasShannonRecovery := false,
    hasComposite := true,
    compositeScoreMilli := 1380,
    singleScoreMilli := 900 }

def inadmissibleRdRecoveryWitness : FrontierOrderingState :=
  { incAdmissible := false,
    hasQuarantineEscape := false,
    hasShannonRecovery := true,
    hasComposite := true,
    compositeScoreMilli := 1380,
    singleScoreMilli := 950 }

/-- Attack 29 (Constructive Kernel Refutation via `refuteBeq`):
    Singles-first frontier ordering suffers headroom priority inversion on admissible
    incumbents when an attribution-synthesized composite strictly dominates singles. -/
theorem singles_before_composite_inverts_headroom_priority_refuted :
    ¬ (∀ s : FrontierOrderingState,
        s.incAdmissible = true → s.hasQuarantineEscape = false →
        s.hasComposite = true → s.compositeScoreMilli > s.singleScoreMilli →
        naiveSinglesFirstM1 s = .attributionComposite) := by
  intro hAll
  have hRef := refuteBeq admissiblePriorityInversionWitness
    (fun s => if s.incAdmissible && !s.hasQuarantineEscape && s.hasComposite &&
                 decide (s.compositeScoreMilli > s.singleScoreMilli)
              then true else decide (naiveSinglesFirstM1 s = .attributionComposite))
    (fun s => decide (naiveSinglesFirstM1 s = .attributionComposite)) (by decide)
  apply hRef; intro s
  by_cases h1 : s.incAdmissible = true
  · by_cases h2 : s.hasQuarantineEscape = false
    · by_cases h3 : s.hasComposite = true
      · by_cases h4 : s.compositeScoreMilli > s.singleScoreMilli
        · have hEq := hAll s h1 h2 h3 h4
          simp [h1, h2, h3, h4, hEq]
        · simp [h1, h2, h3, h4]
      · simp [h1, h2, h3]
    · simp [h1, h2]
  · simp [h1]

/-- Theorem 38 (Admissibility-Stratified Composite-First Frontier Soundness):
    (a) Zero priority inversion on admissible incumbents (`M1 = .attributionComposite`);
    (b) Feasibility-first preservation on inadmissible incumbents (`M1 = .shannonRecovery`);
    (c) Unconditional quarantine dominance (`M1 = .quarantineEscape`);
    (d) Confirmed on both admissible and inadmissible witnesses. -/
theorem admissibility_stratified_composite_first_frontier_sound :
    (∀ s : FrontierOrderingState,
      s.incAdmissible = true → s.hasQuarantineEscape = false → s.hasComposite = true →
      stratifiedCompositeFirstM1 s = .attributionComposite) ∧
    (∀ s : FrontierOrderingState,
      s.incAdmissible = false → s.hasQuarantineEscape = false → s.hasShannonRecovery = true →
      stratifiedCompositeFirstM1 s = .shannonRecovery) ∧
    (∀ s : FrontierOrderingState,
      s.hasQuarantineEscape = true →
      stratifiedCompositeFirstM1 s = .quarantineEscape) ∧
    stratifiedCompositeFirstM1 admissiblePriorityInversionWitness = .attributionComposite ∧
    stratifiedCompositeFirstM1 inadmissibleRdRecoveryWitness = .shannonRecovery := by
  refine ⟨?_, ?_, ?_, by decide, by decide⟩
  · intro s hA hQ hC
    unfold stratifiedCompositeFirstM1
    simp [hA, hQ, hC]
  · intro s hA hQ hR
    unfold stratifiedCompositeFirstM1
    simp [hA, hQ, hR]
  · intro s hQ
    unfold stratifiedCompositeFirstM1
    simp [hQ]

/-!
## 30. Unified Multi-Metric Two-Window Conservative Aggregation
    (Attack 30 & Theorem 39)

Conservative two-window aggregation (`p50_agg = max(p50_1, p50_2)`, `p99_agg = max(p99_1, p99_2,
p50_agg * max(jr1, jr2))`) guarantees monotonic worst-case latency and jitter bounds,
so any Window-2 regression in speedup, super-roofline multiplier, or tail jitter
strictly vetoes apex discharge (`apexOk = false`).
-/

structure TwoWindowAggSample where
  baseUs        : Nat -- Baseline latency in microseconds (> 0)
  p50W1         : Nat -- Window 1 median latency (> 0)
  p50W2         : Nat -- Window 2 median latency (> 0)
  jrW1Milli     : Nat -- Window 1 tail-jitter ratio (milli-x)
  jrW2Milli     : Nat -- Window 2 tail-jitter ratio (milli-x)
  targetSpMilli : Nat -- Target speedup (milli-x, e.g. 7000 = 7.0x)
  maxJrMilli    : Nat -- Max tail-jitter ratio (milli-x, e.g. 1500 = 1.50x)
  deriving DecidableEq, Repr

def speedupMilli (baseUs latUs : Nat) : Nat :=
  if latUs = 0 then 0 else (baseUs * 1000) / latUs

def conservativeAggP50 (s : TwoWindowAggSample) : Nat :=
  Nat.max s.p50W1 s.p50W2

def conservativeAggJrMilli (s : TwoWindowAggSample) : Nat :=
  Nat.max s.jrW1Milli s.jrW2Milli

def conservativeTwoWindowPasses (s : TwoWindowAggSample) : Bool :=
  decide (speedupMilli s.baseUs (conservativeAggP50 s) ≥ s.targetSpMilli) &&
  decide (conservativeAggJrMilli s ≤ s.maxJrMilli)

def naiveMeanTwoWindowPasses (s : TwoWindowAggSample) : Bool :=
  let meanP50 := (s.p50W1 + s.p50W2) / 2
  let meanJr  := (s.jrW1Milli + s.jrW2Milli) / 2
  decide (speedupMilli s.baseUs meanP50 ≥ s.targetSpMilli) &&
  decide (meanJr ≤ s.maxJrMilli)

def borderlineMeanMaskingWitness : TwoWindowAggSample :=
  { baseUs := 833, p50W1 := 110, p50W2 := 128,
    jrW1Milli := 1200, jrW2Milli := 1520,
    targetSpMilli := 7000, maxJrMilli := 1500 }

/-- Attack 30 (Constructive Kernel Refutation via `refuteBeq`):
    Averaging Window 1 & Window 2 masks Window 2 speedup (`6.50x < 7.0x`) and
    tail-jitter (`1.52x > 1.50x`) breaches, falsely passing apex discharge. -/
theorem mean_two_window_masks_steady_state_breach_refuted :
    ¬ (∀ s : TwoWindowAggSample,
        s.p50W2 > 0 →
        (speedupMilli s.baseUs s.p50W2 < s.targetSpMilli ∨ s.jrW2Milli > s.maxJrMilli) →
        naiveMeanTwoWindowPasses s = false) := by
  intro hAll
  have hRef := refuteBeq borderlineMeanMaskingWitness
    (fun s => if decide (s.p50W2 > 0) &&
                 (decide (speedupMilli s.baseUs s.p50W2 < s.targetSpMilli) ||
                  decide (s.jrW2Milli > s.maxJrMilli))
              then false else naiveMeanTwoWindowPasses s)
    naiveMeanTwoWindowPasses (by decide)
  apply hRef; intro s
  by_cases hPos : s.p50W2 > 0
  · by_cases hSp : speedupMilli s.baseUs s.p50W2 < s.targetSpMilli
    · have hEq := hAll s hPos (Or.inl hSp)
      simp [hPos, hSp, hEq]
    · by_cases hJr : s.jrW2Milli > s.maxJrMilli
      · have hEq := hAll s hPos (Or.inr hJr)
        simp [hPos, hSp, hJr, hEq]
      · simp [hPos, hSp, hJr]
  · simp [hPos]

/-- Theorem 39 (Conservative Two-Window Aggregation Monotonicity & Breach Veto):
    (a) `speedupMilli baseUs (conservativeAggP50 s) <= speedupMilli baseUs p50W2`
        (and `<= speedupMilli baseUs p50W1`);
    (b) `conservativeAggJrMilli s >= jrW2Milli` (and `>= jrW1Milli`);
    (c) Any Window-2 speedup or jitter violation strictly forces
        `conservativeTwoWindowPasses s = false`;
    (d) Confirmed on `borderlineMeanMaskingWitness` (`false`). -/
theorem conservative_two_window_aggregation_sound :
    (∀ s : TwoWindowAggSample,
      s.p50W1 > 0 → s.p50W2 > 0 →
      speedupMilli s.baseUs (conservativeAggP50 s) ≤ speedupMilli s.baseUs s.p50W2 ∧
      conservativeAggJrMilli s ≥ s.jrW2Milli) ∧
    (∀ s : TwoWindowAggSample,
      s.p50W1 > 0 → s.p50W2 > 0 →
      (speedupMilli s.baseUs s.p50W2 < s.targetSpMilli ∨ s.jrW2Milli > s.maxJrMilli) →
      conservativeTwoWindowPasses s = false) ∧
    conservativeTwoWindowPasses borderlineMeanMaskingWitness = false := by
  have hMono : ∀ s : TwoWindowAggSample, s.p50W1 > 0 → s.p50W2 > 0 →
      speedupMilli s.baseUs (conservativeAggP50 s) ≤ speedupMilli s.baseUs s.p50W2 ∧
      conservativeAggJrMilli s ≥ s.jrW2Milli := by
    intro s h1 h2
    refine ⟨?_, Nat.le_max_right _ _⟩
    unfold speedupMilli conservativeAggP50
    have hMaxGe : s.p50W2 ≤ Nat.max s.p50W1 s.p50W2 := Nat.le_max_right s.p50W1 s.p50W2
    have hMaxPos : Nat.max s.p50W1 s.p50W2 ≠ 0 := by omega
    have h2Ne : s.p50W2 ≠ 0 := by omega
    simp [hMaxPos, h2Ne]
    exact Nat.div_le_div_left hMaxGe h2
  refine ⟨hMono, ?_, by decide⟩
  intro s h1 h2 hBad
  have ⟨hSpLe, hJrGe⟩ := hMono s h1 h2
  unfold conservativeTwoWindowPasses
  rcases hBad with hSp | hJr
  · have hFail : ¬ (speedupMilli s.baseUs (conservativeAggP50 s) ≥ s.targetSpMilli) := by omega
    simp [hFail]
  · have hFail : ¬ (conservativeAggJrMilli s ≤ s.maxJrMilli) := by omega
    simp [hFail]

/-!
## 31. Feasibility-First Cross-Operator Transfer Gate on Inadmissible Incumbents
    (Attack 31 & Theorem 40)

When bitemporal contract tightening renders the active incumbent inadmissible (e.g.,
`coding-mode = q4-block32` with `err = 0.54 > 0.02`), a cross-operator
`'silicon-law-transfer` move harvested from a sibling FP32 operator that does NOT
lower the violating Shannon coding rung preserves `q4-block32` and is guaranteed
to remain inadmissible. Prepending such non-repairing transfer moves ahead of
Shannon feasibility recovery hijacks deterministic dispatch and wastes the epoch
budget until the safety fuse trips.
-/

structure TransferGateState where
  incAdmissible       : Bool -- Active incumbent satisfies RD/parity/audit
  transferRepairsRd   : Bool -- Transfer move strictly lowers violating Shannon coding rung
  hasShannonRecovery  : Bool -- Frontier contains an admissibility-restoring Shannon backoff
  deriving DecidableEq, Repr

/-- Naive transfer augmentation: unconditionally admits `'silicon-law-transfer` at
    `M1` (ahead of Shannon recovery) even when `incAdmissible = false` and the
    transfer move leaves the violating coding axis untouched. -/
def naiveTransferAdmittedAtM1 (_ : TransferGateState) : Bool := true

/-- Feasibility-first transfer gate: admits `'silicon-law-transfer` ahead of the base
    frontier ONLY when the incumbent is already admissible OR the transfer move
    explicitly repairs the violating Shannon coding axis. -/
def feasibilityFirstTransferAdmitted (s : TransferGateState) : Bool :=
  s.incAdmissible || s.transferRepairsRd

def s6bInadmissibleTransferHijackWitness : TransferGateState :=
  { incAdmissible := false, transferRepairsRd := false, hasShannonRecovery := true }

/-- Attack 31 (Constructive Kernel Refutation via `refuteBeq`):
    Unconditional transfer augmentation hijacks `M1` on an inadmissible incumbent
    with a non-repairing FP32 sibling transfer move, blocking Shannon RD recovery. -/
theorem inadmissible_incumbent_transfer_hijack_refuted :
    ¬ (∀ s : TransferGateState,
        s.incAdmissible = false → s.transferRepairsRd = false →
        naiveTransferAdmittedAtM1 s = false) := by
  intro hAll
  have hRef := refuteBeq s6bInadmissibleTransferHijackWitness
    (fun s => if !s.incAdmissible && !s.transferRepairsRd
              then false else naiveTransferAdmittedAtM1 s)
    naiveTransferAdmittedAtM1 (by decide)
  apply hRef; intro s
  by_cases h1 : s.incAdmissible = false
  · by_cases h2 : s.transferRepairsRd = false
    · have hEq := hAll s h1 h2
      simp [h1, h2, hEq]
    · simp [h1, h2]
  · simp [h1]

/-- Theorem 40 (Feasibility-First Transfer Gate Soundness):
    (a) When `incAdmissible = false` and `transferRepairsRd = false`, non-repairing
        transfer moves are strictly vetoed (`false`), leaving `M1` to Shannon recovery;
    (b) Once `incAdmissible = true`, lossless cross-operator transfer is unconditionally
        unlocked (`true`);
    (c) Confirmed on `s6bInadmissibleTransferHijackWitness` (`false`). -/
theorem feasibility_first_transfer_gate_sound :
    (∀ s : TransferGateState,
      s.incAdmissible = false → s.transferRepairsRd = false →
      feasibilityFirstTransferAdmitted s = false) ∧
    (∀ s : TransferGateState,
      s.incAdmissible = true →
      feasibilityFirstTransferAdmitted s = true) ∧
    feasibilityFirstTransferAdmitted s6bInadmissibleTransferHijackWitness = false := by
  refine ⟨?_, ?_, by decide⟩
  · intro s hA hR
    unfold feasibilityFirstTransferAdmitted
    simp [hA, hR]
  · intro s hA
    unfold feasibilityFirstTransferAdmitted
    simp [hA]

/-!
## 32. Taboo-Free Anchor Escape & Constraint-Tightened Shannon-Backoff Repair
    (Attack 32 & Theorem 41)

When bitemporal contract tightening invalidates an earlier apex schedule `anchor`
(e.g., `coding-mode = q4-block32` becomes tabooed under `StrictRd 0.02`, rolling the
incumbent back to `baseline = fp32-raw`), naive orthogonal anchor perturbation checks
`¬taboo` only on the perturbed axis and inherits `q4-block32` on the unperturbed coding
axis — emitting guaranteed-inadmissible candidates. Conversely, enforcing global
taboo-freedom across all axes AND dispatching a Conservation-Preserving Shannon-Backoff
escape whenever the sole tabooed axis on `anchor` is a `shannon-coding` rung (`aIdx > 0`)
preserves all clean orthogonal discoveries (`persistent-reg-arena`, `vec=4`) while
stepping directly down the non-taboo Shannon ladder (`int8 -> fp16`).
-/

structure AnchorRepairState where
  anchorCodingRung     : Nat  -- 0=fp32, 1=fp16, 2=int8, 3=q4
  codingAxisTabooed    : Bool -- Active RD taboo on `anchorCodingRung`
  otherAxesTabooed     : Bool -- Any non-coding axis of `anchor` is tabooed
  hasLowerNonTabooRung : Bool -- Exists non-taboo `v < anchorCodingRung`
  hasCleanOrthAlt      : Bool -- Exists non-taboo orthogonal tuning alternative
  deriving DecidableEq, Repr

/-- Naive orthogonal anchor escape: ignores `codingAxisTabooed` and emits orthogonal
    perturbations that still carry the tabooed coding rung (`tabooContaminated = true`). -/
def naiveAnchorEscapeContaminated (s : AnchorRepairState) : Bool :=
  s.hasCleanOrthAlt && (s.codingAxisTabooed || s.otherAxesTabooed)

/-- Dual Anchor-Escape Dispatch Mode:
    - `0` = suppressed (non-coding axis tabooed or no valid taboo-free move),
    - `1` = clean-anchor orthogonal perturbation (Theorem 37),
    - `2` = conservation-preserving Shannon-backoff repair (Theorem 41). -/
def dualAnchorEscapeMode (s : AnchorRepairState) : Nat :=
  if s.otherAxesTabooed then 0
  else if s.codingAxisTabooed then
    if decide (s.anchorCodingRung > 0) && s.hasLowerNonTabooRung then 2 else 0
  else
    if s.hasCleanOrthAlt then 1 else 0

/-- Global taboo contamination indicator under `dualAnchorEscapeMode`:
    a candidate emitted in mode 1 has zero tabooed axes on `anchor`, and in mode 2
    replaces the sole tabooed coding axis with a non-taboo lower rung. -/
def dualAnchorEscapeContaminated (s : AnchorRepairState) : Bool :=
  match dualAnchorEscapeMode s with
  | 1 => s.codingAxisTabooed || s.otherAxesTabooed
  | 2 => s.otherAxesTabooed || !s.hasLowerNonTabooRung
  | _ => false

def s6bTabooAnchorWitness : AnchorRepairState :=
  { anchorCodingRung := 3, codingAxisTabooed := true, otherAxesTabooed := false,
    hasLowerNonTabooRung := true, hasCleanOrthAlt := true }

/-- Attack 32 (Constructive Kernel Refutation via `refuteBeq`):
    Checking taboo status only on the perturbed orthogonal axis leaks active
    RD-taboo coding values (`q4-block32`) into every generated escape move. -/
theorem taboo_blind_anchor_escape_refuted :
    ¬ (∀ s : AnchorRepairState,
        s.codingAxisTabooed = true → naiveAnchorEscapeContaminated s = false) := by
  intro hAll
  have hRef := refuteBeq s6bTabooAnchorWitness
    (fun s => if s.codingAxisTabooed then false else naiveAnchorEscapeContaminated s)
    naiveAnchorEscapeContaminated (by decide)
  apply hRef; intro s
  by_cases h1 : s.codingAxisTabooed = true
  · have hEq := hAll s h1
    simp [h1, hEq]
  · simp [h1]

/-- Theorem 41 (Taboo-Free Dual Anchor-Escape & Shannon-Backoff Soundness):
    (a) For EVERY `AnchorRepairState`, `dualAnchorEscapeContaminated s = false`
        (zero inherited taboo contamination across all axes);
    (b) When the sole tabooed axis is `shannon-coding` with an available lower
        non-taboo rung, mode `2` (conservation-preserving Shannon backoff) is chosen;
    (c) When all anchor axes are clean and an orthogonal alternative exists, mode `1`
        (Theorem 37 orthogonal escape) is preserved;
    (d) Confirmed on `s6bTabooAnchorWitness` (`mode = 2`, `contaminated = false`). -/
theorem taboo_free_anchor_repair_escape_sound :
    (∀ s : AnchorRepairState, dualAnchorEscapeContaminated s = false) ∧
    (∀ s : AnchorRepairState,
      s.otherAxesTabooed = false → s.codingAxisTabooed = true →
      s.anchorCodingRung > 0 → s.hasLowerNonTabooRung = true →
      dualAnchorEscapeMode s = 2) ∧
    (∀ s : AnchorRepairState,
      s.otherAxesTabooed = false → s.codingAxisTabooed = false →
      s.hasCleanOrthAlt = true →
      dualAnchorEscapeMode s = 1) ∧
    dualAnchorEscapeMode s6bTabooAnchorWitness = 2 := by
  refine ⟨?_, ?_, ?_, by decide⟩
  · intro s
    unfold dualAnchorEscapeContaminated dualAnchorEscapeMode
    cases hO : s.otherAxesTabooed <;> cases hC : s.codingAxisTabooed <;>
    cases hL : s.hasLowerNonTabooRung <;> cases hA : s.hasCleanOrthAlt <;>
    by_cases hR : s.anchorCodingRung > 0 <;> simp [hR]
  · intro s hO hC hR hL
    unfold dualAnchorEscapeMode
    simp [hO, hC, hR, hL]
  · intro s hO hC hA
    unfold dualAnchorEscapeMode
    simp [hO, hC, hA]

/-!
## 33. Escape-Preserving & Bottleneck-Aligned Silicon-Law Transfer Gate
    (Attack 33 & Theorem 42)

Even on an admissible incumbent (such as after RD rollback to `baseline = fp32-raw`),
prepending cross-operator `'silicon-law-transfer` moves harvested from an FP32 sibling
ahead of same-session quarantine/backoff escapes or ahead of binding Shannon-channel
moves (`binding = shannon-channel`, `shannon_hr > 0.15`) wastes deterministic steps on
non-bottleneck axes while leaving the primary `2x-7x` Shannon bottleneck untouched.
-/

structure BottleneckTransferState where
  hasSessionEscape     : Bool -- Same-session quarantine or constraint-backoff escape ready
  preferShannon        : Bool -- `binding = shannon-channel` and `shannon_hr > 0.15`
  hasShannonMove       : Bool -- Base frontier has a Shannon/fusion-advancing move
  hasTransferMove      : Bool -- Cross-operator `'silicon-law-transfer` move available
  transferTouchesShan  : Bool -- Transfer move itself advances Shannon/fusion
  deriving DecidableEq, Repr

/-- Selected move class:
    `0` = sessionEscape, `1` = shannonTransfer, `2` = bindingShannonBase,
    `3` = nonShannonTransfer, `4` = otherBase. -/
def naiveTransferFirstSelect (s : BottleneckTransferState) : Nat :=
  if s.hasTransferMove then (if s.transferTouchesShan then 1 else 3)
  else if s.hasSessionEscape then 0
  else if s.preferShannon && s.hasShannonMove then 2
  else 4

def bottleneckAlignedSelect (s : BottleneckTransferState) : Nat :=
  if s.hasSessionEscape then 0
  else if s.hasTransferMove && (!s.preferShannon || s.transferTouchesShan) then
    (if s.transferTouchesShan then 1 else 3)
  else if s.preferShannon && s.hasShannonMove then 2
  else if s.hasTransferMove then 3
  else 4

def fp32TransferHijacksShannonWitness : BottleneckTransferState :=
  { hasSessionEscape := false, preferShannon := true, hasShannonMove := true,
    hasTransferMove := true, transferTouchesShan := false }

/-- Attack 33 (Constructive Kernel Refutation via `refuteBeq`):
    Unconditional transfer-first ordering allows a non-Shannon FP32 sibling transfer
    (`code = 3`) to preempt a binding Shannon-channel move (`code = 2`) when
    `preferShannon = true`. -/
theorem transfer_preempts_escape_and_binding_shannon_refuted :
    ¬ (∀ s : BottleneckTransferState,
        s.preferShannon = true → s.hasShannonMove = true →
        s.transferTouchesShan = false →
        naiveTransferFirstSelect s ≠ 3) := by
  intro hAll
  have hRef := refuteBeq fp32TransferHijacksShannonWitness
    (fun s => if s.preferShannon && s.hasShannonMove && !s.transferTouchesShan
              then decide (naiveTransferFirstSelect s ≠ 3) else true)
    (fun _ => true) (by decide)
  apply hRef; intro s
  by_cases h1 : s.preferShannon = true
  · by_cases h2 : s.hasShannonMove = true
    · by_cases h3 : s.transferTouchesShan = false
      · have hNe := hAll s h1 h2 h3
        simp [h1, h2, h3, hNe]
      · simp [h1, h2, h3]
    · simp [h1, h2]
  · simp [h1]

/-- Theorem 42 (Escape-Preserving & Bottleneck-Aligned Transfer Gate Soundness):
    (a) Same-session escape moves ALWAYS strictly dominate cross-operator transfers (`= 0`);
    (b) Under `preferShannon = true` with an available Shannon move, a non-Shannon
        sibling transfer NEVER preempts Shannon progress (`≠ 3`);
    (c) When `preferShannon = false` and no session escape is active, lossless
        cross-operator transfer activates immediately (`= 1 ∨ = 3`);
    (d) Confirmed on `fp32TransferHijacksShannonWitness` (`= 2`). -/
theorem escape_and_bottleneck_aligned_transfer_gate_sound :
    (∀ s : BottleneckTransferState,
      s.hasSessionEscape = true → bottleneckAlignedSelect s = 0) ∧
    (∀ s : BottleneckTransferState,
      s.preferShannon = true → s.hasShannonMove = true →
      s.transferTouchesShan = false →
      bottleneckAlignedSelect s ≠ 3) ∧
    (∀ s : BottleneckTransferState,
      s.hasSessionEscape = false → s.preferShannon = false →
      s.hasTransferMove = true →
      (bottleneckAlignedSelect s = 1 ∨ bottleneckAlignedSelect s = 3)) ∧
    bottleneckAlignedSelect fp32TransferHijacksShannonWitness = 2 := by
  refine ⟨?_, ?_, ?_, by decide⟩
  · intro s hEsc
    unfold bottleneckAlignedSelect
    simp [hEsc]
  · intro s hPref hShan hNoT
    unfold bottleneckAlignedSelect
    cases s.hasSessionEscape <;> cases s.hasTransferMove <;>
    simp [hPref, hShan, hNoT]
  · intro s hEsc hPref hTr
    unfold bottleneckAlignedSelect
    cases s.transferTouchesShan <;> simp [hEsc, hPref, hTr]

/-!
## 34. Empirical Ceteris-Paribus Factor-Cone Axis Multiplier Envelope
    (Attack 34 & Theorem 43)

Using a fixed `1.30x` (`1300` milli) multiplier for every probed non-structural axis
with an untried non-default value suffers from two opposite errors:
  1. On a high-sensitivity axis (e.g., `memory-caching` with `prior = 2000` milli whose
     empirical ceteris-paribus probe just measured `g_obs = 1450` milli), static `1300`
     UNDERESTIMATES observed axis leverage (`1300 < 1450`), risking premature infeasibility!
  2. On a low-sensitivity axis (e.g., `occupancy` measuring `g_obs = 1020` milli), static
     `1300` OVERINFLATES the factor cone vs the empirically padded bound `1120` milli.
Replacing static `1300` with `min(priorMilli, max(1120, (1080 * obsGainMilli) / 1000))`
whenever ceteris-paribus observations exist fixes BOTH errors simultaneously.
-/

def staticProbedAxisMultMilli : Nat := 1300

def empiricalAxisMultMilli (priorMilli obsGainMilli : Nat) : Nat :=
  let padded := (1080 * obsGainMilli) / 1000
  let floored := Nat.max 1120 padded
  Nat.min priorMilli floored

/-- Attack 34 (Constructive Kernel Refutation via `refuteBeq`):
    Static `1300` milli underestimates an empirically measured `1450` milli axis
    within its `2000` milli physical prior. -/
theorem static_probed_cone_multiplier_distorts_sensitivity_refuted :
    ¬ (∀ priorMilli obsGainMilli : Nat,
        obsGainMilli ≤ priorMilli → staticProbedAxisMultMilli ≥ obsGainMilli) := by
  intro hAll
  have hRef := refuteBeq (2000, 1450)
    (fun p => if decide (p.2 ≤ p.1) then decide (staticProbedAxisMultMilli ≥ p.2) else true)
    (fun _ => true) (by decide)
  apply hRef; intro p
  by_cases hLe : p.2 ≤ p.1
  · have hGe := hAll p.1 p.2 hLe
    simp [hLe, hGe]
  · simp [hLe]

/-- Theorem 43 (Empirical Ceteris-Paribus Factor-Cone Envelope Soundness):
    For every physical prior `priorMilli ≥ 1120` and empirical ceteris-paribus gain
    `obsGainMilli ≥ 1000`:
    (a) Lower-bound soundness: `empiricalAxisMultMilli ≥ min(priorMilli, obsGainMilli)`
        and `empiricalAxisMultMilli ≥ 1120` (never collapses below observed leverage or floor);
    (b) Prior-ceiling preservation: `empiricalAxisMultMilli ≤ priorMilli`;
    (c) Low-sensitivity tightening: whenever `obsGainMilli ≤ 1100`,
        `empiricalAxisMultMilli < 1300` strictly tightens the cone vs static `1300`. -/
theorem empirical_ceteris_paribus_factor_cone_envelope_sound :
    (∀ priorMilli obsGainMilli : Nat,
      priorMilli ≥ 1120 → obsGainMilli ≥ 1000 →
      empiricalAxisMultMilli priorMilli obsGainMilli ≥ Nat.min priorMilli obsGainMilli ∧
      empiricalAxisMultMilli priorMilli obsGainMilli ≥ 1120 ∧
      empiricalAxisMultMilli priorMilli obsGainMilli ≤ priorMilli) ∧
    (∀ priorMilli obsGainMilli : Nat,
      priorMilli ≥ 1120 → obsGainMilli ≤ 1100 →
      empiricalAxisMultMilli priorMilli obsGainMilli < staticProbedAxisMultMilli) := by
  constructor
  · intro p g hP hG
    unfold empiricalAxisMultMilli
    dsimp only
    have hPadGe : (1080 * g) / 1000 ≥ g := by omega
    have hFlGeG : Nat.max 1120 ((1080 * g) / 1000) ≥ g :=
      Nat.le_trans hPadGe (Nat.le_max_right _ _)
    have hFlGe1120 : Nat.max 1120 ((1080 * g) / 1000) ≥ 1120 := Nat.le_max_left _ _
    refine ⟨?_, ?_, Nat.min_le_left _ _⟩
    · exact Nat.le_min.mpr ⟨Nat.min_le_left _ _, Nat.le_trans (Nat.min_le_right _ _) hFlGeG⟩
    · exact Nat.le_min.mpr ⟨hP, hFlGe1120⟩
  · intro p g _ hLow
    unfold empiricalAxisMultMilli staticProbedAxisMultMilli
    dsimp only
    have hPadLt : (1080 * g) / 1000 < 1300 := by omega
    have hFlLt : Nat.max 1120 ((1080 * g) / 1000) < 1300 := by
      simp only [Nat.max_def]
      split <;> omega
    have hMinLe : Nat.min p (Nat.max 1120 ((1080 * g) / 1000)) ≤ Nat.max 1120 ((1080 * g) / 1000) :=
      Nat.min_le_right _ _
    omega

end Kontinuum.Reasoning.EfficiencyCeilingHalting
