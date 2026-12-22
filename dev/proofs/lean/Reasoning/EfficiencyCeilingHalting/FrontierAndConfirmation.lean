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

end Kontinuum.Reasoning.EfficiencyCeilingHalting
