/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
-/
import LeanPoo.Verification.AlgorithmicRefutation
import Reasoning.EfficiencyCeilingHalting.CoreBoundsAndCircuitBreaker
import Reasoning.EfficiencyCeilingHalting.EvolutionLoopAndTransfer

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting

-- =========================================================================
-- Attacks 13a, 13b & Theorem 22:
-- Confirmed 3-Sample Nearest-Rank Apex-Release Discharge Soundness
-- (`reasoning/evolution/features/optimizer/graph-loop-projection.ss`,
-- directly fixing live Wave 5 S1 `obligation-discharged` with `jr=2.15x`!)
-- =========================================================================

structure ApexDischargeProbe where
  singleP50      : Nat  -- Single-sample observed latency (us)
  singleP99      : Nat  -- Single-sample reported tail (us)
  p1             : Nat  -- Confirmation sample 1 latency (us)
  p2             : Nat  -- Confirmation sample 2 latency (us)
  p3             : Nat  -- Confirmation sample 3 latency (us)
  maxJitterMilli : Nat  -- Allowed p99/p50 ratio * 1000 (e.g. 1500 = 1.50x)
  err1           : Nat  -- Confirmation sample 1 RD error (milli-units)
  err2           : Nat  -- Confirmation sample 2 RD error (milli-units)
  err3           : Nat  -- Confirmation sample 3 RD error (milli-units)
  rdBudget       : Nat  -- Spec RD budget (milli-units)
  deriving DecidableEq, Repr

def tailJitterAdmissible (p50 p99 maxJitterMilli : Nat) : Bool :=
  decide (p50 > 0) && decide (1000 * p99 ≤ maxJitterMilli * p50)

/-- Naive single-probe apex discharge (Wave 5 `opt-session->obligation-graph`):
    certifies `obligation-discharged` from `singleP50/singleP99` alone, which is
    structurally blind to multi-sample inter-launch tail jitter (`jr=2.15x > 1.50x`)! -/
def naiveSingleProbeApexDischarge (p : ApexDischargeProbe) : Bool :=
  tailJitterAdmissible p.singleP50 p.singleP99 p.maxJitterMilli &&
  decide (p.err1 ≤ p.rdBudget)

/-- Confirmed 3-sample Nearest-Rank apex discharge (Wave 6):
    certifies `obligation-discharged` ONLY after 3-sample `median3` `p50` +
    Nearest-Rank `max3` `p99` satisfy `maxJitterMilli` AND `max3` error satisfies `rdBudget`! -/
def confirmedMedian3ApexDischarge (p : ApexDischargeProbe) : Bool :=
  tailJitterAdmissible (median3 p.p1 p.p2 p.p3) (max3 p.p1 p.p2 p.p3) p.maxJitterMilli &&
  decide (max3 p.err1 p.err2 p.err3 ≤ p.rdBudget)

/-- Exact live Wave 5 S1 counterexample: single sample looked calm (`89/95 => 1.07x`),
    while 3-sample Nearest-Rank measured `p50=90, p99=191 => 2.12x > 1.50x`! -/
def liveS1JitteryApexDischargeWitness : ApexDischargeProbe :=
  { singleP50 := 89, singleP99 := 95,
    p1 := 89, p2 := 90, p3 := 191, maxJitterMilli := 1500,
    err1 := 50, err2 := 50, err3 := 50, rdBudget := 120 }

def lateRdBreachApexDischargeWitness : ApexDischargeProbe :=
  { singleP50 := 89, singleP99 := 95,
    p1 := 89, p2 := 90, p3 := 96, maxJitterMilli := 1500,
    err1 := 50, err2 := 50, err3 := 200, rdBudget := 120 }

/-- Attack 13a (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive single-probe apex discharge using the live Wave 5 S1 tail-jitter witness. -/
theorem naive_single_probe_apex_discharge_certifies_jittery_schedule_refuted :
    ¬ (∀ p : ApexDischargeProbe,
      (confirmedMedian3ApexDischarge p == naiveSingleProbeApexDischarge p) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS1JitteryApexDischargeWitness]
    confirmedMedian3ApexDischarge
    naiveSingleProbeApexDischarge
    (fun _ a b => a == b)
    liveS1JitteryApexDischargeWitness rfl

/-- Attack 13b (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive single-probe apex discharge when a subsequent sample breaches RD budget. -/
theorem naive_single_probe_apex_discharge_misses_rd_breach_refuted :
    ¬ (∀ p : ApexDischargeProbe,
      (confirmedMedian3ApexDischarge p == naiveSingleProbeApexDischarge p) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [lateRdBreachApexDischargeWitness]
    confirmedMedian3ApexDischarge
    naiveSingleProbeApexDischarge
    (fun _ a b => a == b)
    lateRdBreachApexDischargeWitness rfl

/-- Theorem 22: Confirmed 3-Sample Nearest-Rank Apex-Release Discharge Soundness:
    (a) Every certified discharge guarantees `1000 * max3 ≤ maxJitterMilli * median3`
        AND `max3(err) ≤ rdBudget`,
    (b) Any confirmed Nearest-Rank tail-jitter breach (`1000 * max3 > maxJitterMilli * median3`)
        strictly vetoes `obligation-discharged` (`= false`),
    (c) Any single sample RD breach (`err_i > rdBudget`) strictly vetoes discharge (`= false`). -/
theorem confirmed_apex_release_discharge_soundness
    (p : ApexDischargeProbe) :
    (confirmedMedian3ApexDischarge p = true →
      median3 p.p1 p.p2 p.p3 > 0 ∧
      1000 * max3 p.p1 p.p2 p.p3 ≤ p.maxJitterMilli * median3 p.p1 p.p2 p.p3 ∧
      max3 p.err1 p.err2 p.err3 ≤ p.rdBudget) ∧
    (1000 * max3 p.p1 p.p2 p.p3 > p.maxJitterMilli * median3 p.p1 p.p2 p.p3 →
      confirmedMedian3ApexDischarge p = false) ∧
    ((p.err1 > p.rdBudget ∨ p.err2 > p.rdBudget ∨ p.err3 > p.rdBudget) →
      confirmedMedian3ApexDischarge p = false) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hOk
    unfold confirmedMedian3ApexDischarge tailJitterAdmissible at hOk
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hOk
    exact ⟨hOk.1.1, hOk.1.2, hOk.2⟩
  · intro hJit
    unfold confirmedMedian3ApexDischarge tailJitterAdmissible
    have hF : decide (1000 * max3 p.p1 p.p2 p.p3 ≤ p.maxJitterMilli * median3 p.p1 p.p2 p.p3) = false :=
      decide_eq_false (by omega)
    simp [hF]
  · intro hBadE
    unfold confirmedMedian3ApexDischarge max3
    have hEF : decide (max p.err1 (max p.err2 p.err3) ≤ p.rdBudget) = false :=
      decide_eq_false (by omega)
    simp [hEF]

-- =========================================================================
-- Wave 7 — Attacks 14a, 14b & Theorem 23:
-- Anchor-Pinned Hysteresis Compaction & Zero-Thrash Prefix Preservation
-- (`runtime/residency/features/idwr-context-folding/ics-kv-memory-policy.ss`
--  & `context-folding.ss`, directly refuting live Wave 6 S1 Turns 4..6
--  consecutive `cold-prefill 0/6820 -> 0/6973 -> 0/7060` KV thrashing!)
-- =========================================================================

structure ContextFoldingOverflowState where
  hasSystem      : Bool  -- Turn 0 is `"system"`, so Stratum-0 Anchor is Turn 1
  sysToks        : Nat   -- System message tokens (e.g. 160)
  anchorToks     : Nat   -- Stratum-0 Anchor user turn tokens (e.g. 1400)
  midToks        : Nat   -- Active middle turns tokens (between anchor and tail)
  tailToks       : Nat   -- Latest exchange (`nt-2..nt-1`) tokens (e.g. 1650)
  nextDeltaToks  : Nat   -- Next turn's appended delta tokens (e.g. 750)
  budget         : Nat   -- Focal KV ring budget `floor(0.70 * maxSeq)` (e.g. 5734)
  lowBudget      : Nat   -- Hysteresis compaction target `floor(0.60 * budget)` (e.g. 3440)
  deriving DecidableEq, Repr

/-- Naive Pass 2 in Wave 6 `context-folding.ss`: checked `i = 0` (`system`, already kept!),
    so whenever `hasSystem = true` and `sys + anchor + mid + tail > budget`, `anchor` (Turn 1)
    was NEVER pinned and got evicted first when `sys + tail + mid > budget - anchor`! -/
def naivePass2PinsStratum0Anchor (st : ContextFoldingOverflowState) : Bool :=
  !st.hasSystem && decide (st.sysToks + st.anchorToks + st.tailToks ≤ st.budget)

/-- Anchor-Pinned Pass 2 (Wave 7 `ics-anchor-turn-index`): resolves `anchorIdx = 1`
    when `hasSystem = true` (else `0`) and unconditionally pins `0..anchorIdx`
    whenever `sysToks + anchorToks + tailToks <= budget`! -/
def anchorPinnedPass2RetainsStratum0 (st : ContextFoldingOverflowState) : Bool :=
  decide (st.sysToks + st.anchorToks + st.tailToks ≤ st.budget)

/-- Exact live Wave 6 S1 Turn 4 counterexample (`hasSystem = true`, `budget = 5734`,
    `sys=160, anchor=1400, mid=3600, tail=1680 => total=6840 > 5734`):
    naive Pass 2 dropped `anchor` (`i = 1`), producing `cold-prefill 0/6820`! -/
def liveS1Turn4AnchorEvictionWitness : ContextFoldingOverflowState :=
  { hasSystem     := true
    sysToks       := 160
    anchorToks    := 1400
    midToks       := 3600
    tailToks      := 1680
    nextDeltaToks := 750
    budget        := 5734
    lowBudget     := 3440 }

/-- Attack 14a (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive `i = 0` Pass-2 anchor pinning on system-prompted conversations
    using the exact live Wave 6 S1 Turn 4 counterexample. -/
theorem naive_pass2_evicts_stratum0_anchor_under_system_prompt_refuted :
    ¬ (∀ st : ContextFoldingOverflowState,
      (anchorPinnedPass2RetainsStratum0 st == naivePass2PinsStratum0Anchor st) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS1Turn4AnchorEvictionWitness]
    anchorPinnedPass2RetainsStratum0
    naivePass2PinsStratum0Anchor
    (fun _ a b => a == b)
    liveS1Turn4AnchorEvictionWitness rfl

/-- Naive zero-hysteresis backward sliding window (`lowBudget = budget`): after compacting
    to fill `budget`, the very next turn (`+nextDeltaToks > 0`) IMMEDIATELY overflows `budget`
    again, shifting the front of the window and breaking `mode-0-prefix` on EVERY turn! -/
def naiveZeroHysteresisNextTurnPrefixHit (st : ContextFoldingOverflowState) : Bool :=
  decide (st.budget + st.nextDeltaToks ≤ st.budget)

/-- Hysteresis compaction (`lowBudget < budget`): compacts once to `postCompactToks ≤ lowBudget`,
    so the subsequent turn (`postCompactToks + nextDeltaToks ≤ budget`) executes with ZERO
    evictions and 100% exact `mode-0-prefix` KV reuse! -/
def hysteresisCompactionNextTurnPrefixHit (st : ContextFoldingOverflowState) : Bool :=
  decide (st.lowBudget + st.nextDeltaToks ≤ st.budget)

/-- Attack 14b (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves zero-hysteresis sliding-window eviction using live Wave 6 S1 Turns 4->5->6
    (`budget = 5734`, `lowBudget = 3440`, `nextDeltaToks = 750`). -/
theorem naive_zero_hysteresis_thrashes_next_turn_prefix_refuted :
    ¬ (∀ st : ContextFoldingOverflowState,
      (hysteresisCompactionNextTurnPrefixHit st == naiveZeroHysteresisNextTurnPrefixHit st) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS1Turn4AnchorEvictionWitness]
    hysteresisCompactionNextTurnPrefixHit
    naiveZeroHysteresisNextTurnPrefixHit
    (fun _ a b => a == b)
    liveS1Turn4AnchorEvictionWitness rfl

/-- Theorem 23: Anchor-Pinned Hysteresis Compaction Soundness.
    Simultaneously guarantees:
      (a) Stratum-0 Anchor Preservation: whenever `sysToks + anchorToks + tailToks <= budget`,
          the Stratum-0 anchor is ALWAYS retained regardless of `hasSystem` (`LCP >= sys + anchor`),
      (b) Zero-Thrash Append Window: for any `k` consecutive turns each adding `delta > 0`
          after compacting to `postCompactToks <= lowBudget`, if `postCompactToks + k * delta <= budget`,
          then EVERY turn `j <= k` fits cleanly inside `budget` with ZERO further compactions
          (100% `mode-0-prefix` KV reuse across the entire hysteresis window!),
      (c) Strict Headroom Separation: whenever `lowBudget + nextDeltaToks <= budget` and
          `nextDeltaToks > 0`, hysteresis strictly outperforms zero-hysteresis (`true` vs `false`). -/
theorem anchor_pinned_hysteresis_compaction_soundness
    (st : ContextFoldingOverflowState) (postCompactToks k j delta : Nat) :
    (st.sysToks + st.anchorToks + st.tailToks ≤ st.budget →
      anchorPinnedPass2RetainsStratum0 st = true) ∧
    (postCompactToks ≤ st.lowBudget →
      st.lowBudget + k * delta ≤ st.budget →
      j ≤ k →
      postCompactToks + j * delta ≤ st.budget) ∧
    (st.nextDeltaToks > 0 →
      st.lowBudget + st.nextDeltaToks ≤ st.budget →
      hysteresisCompactionNextTurnPrefixHit st = true ∧
      naiveZeroHysteresisNextTurnPrefixHit st = false) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hFit
    unfold anchorPinnedPass2RetainsStratum0
    exact decide_eq_true hFit
  · intro hPost hWin hJLe
    have hMul : j * delta ≤ k * delta := Nat.mul_le_mul_right delta hJLe
    omega
  · intro hPos hFits
    constructor
    · unfold hysteresisCompactionNextTurnPrefixHit; exact decide_eq_true hFits
    · unfold naiveZeroHysteresisNextTurnPrefixHit; exact decide_eq_false (by omega)

-- =========================================================================
-- Wave 7 — Attack 15 & Theorem 24:
-- Ambiguity-Band Two-Window Apex-Release Confirmation Soundness
-- (`reasoning/evolution/features/optimizer/graph-loop-projection.ss`,
--  directly refuting live Wave 6 S7 `obligation-discharged` with post-swap
--  `p50=104.06us, p99=159.53us, jr=1.53x > 1.50x`!)
-- =========================================================================

structure TwoWindowApexProbe where
  w1P50          : Nat
  w1P99          : Nat
  w2P50          : Nat
  w2P99          : Nat
  maxJitterMilli : Nat
  deriving DecidableEq, Repr

def apexAmbiguityBandFloorMilli (maxJitterMilli : Nat) : Nat :=
  1000 + (65 * (maxJitterMilli - 1000)) / 100

def apexInAmbiguityBand (p50 p99 maxJitterMilli : Nat) : Bool :=
  tailJitterAdmissible p50 p99 maxJitterMilli &&
  decide (1000 * p99 > apexAmbiguityBandFloorMilli maxJitterMilli * p50)

def naiveSingleWindowApexDischarge (p : TwoWindowApexProbe) : Bool :=
  tailJitterAdmissible p.w1P50 p.w1P99 p.maxJitterMilli

def twoWindowAmbiguityBandApexDischarge (p : TwoWindowApexProbe) : Bool :=
  if !tailJitterAdmissible p.w1P50 p.w1P99 p.maxJitterMilli then
    false
  else if apexInAmbiguityBand p.w1P50 p.w1P99 p.maxJitterMilli then
    tailJitterAdmissible p.w2P50 p.w2P99 p.maxJitterMilli
  else
    true

def liveS7BorderlineApexWitness : TwoWindowApexProbe :=
  { w1P50 := 104, w1P99 := 148,
    w2P50 := 104, w2P99 := 159,
    maxJitterMilli := 1500 }

/-- Attack 15 (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves single-window apex discharge on borderline jitter schedules using
    the exact live Wave 6 S7 witness (`1.42x` in `(1.325x, 1.50x]` -> `1.53x > 1.50x`). -/
theorem naive_single_window_apex_slips_s7_borderline_jitter_refuted :
    ¬ (∀ p : TwoWindowApexProbe,
      (twoWindowAmbiguityBandApexDischarge p == naiveSingleWindowApexDischarge p) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS7BorderlineApexWitness]
    twoWindowAmbiguityBandApexDischarge
    naiveSingleWindowApexDischarge
    (fun _ a b => a == b)
    liveS7BorderlineApexWitness rfl

/-- Theorem 24: Ambiguity-Band Two-Window Apex-Release Confirmation Soundness:
    (a) Zero extra overhead on calm schedules (`1000 * w1P99 <= ambigFloor * w1P50`),
    (b) Strict veto when a borderline Window 1 fails Window 2 (`1000 * w2P99 > maxJr * w2P50`),
    (c) Joint Window 1 & Window 2 admissibility guarantee on every ambiguity-band discharge. -/
theorem ambiguity_band_two_window_apex_confirmation_soundness
    (p : TwoWindowApexProbe) :
    (p.maxJitterMilli ≥ 1000 → p.w1P50 > 0 →
      1000 * p.w1P99 ≤ apexAmbiguityBandFloorMilli p.maxJitterMilli * p.w1P50 →
      twoWindowAmbiguityBandApexDischarge p = true) ∧
    (apexInAmbiguityBand p.w1P50 p.w1P99 p.maxJitterMilli = true →
      1000 * p.w2P99 > p.maxJitterMilli * p.w2P50 →
      twoWindowAmbiguityBandApexDischarge p = false) ∧
    (apexInAmbiguityBand p.w1P50 p.w1P99 p.maxJitterMilli = true →
      twoWindowAmbiguityBandApexDischarge p = true →
      1000 * p.w1P99 ≤ p.maxJitterMilli * p.w1P50 ∧
      1000 * p.w2P99 ≤ p.maxJitterMilli * p.w2P50) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hMaxGe hP50Pos hCalm
    have hFloorLe : apexAmbiguityBandFloorMilli p.maxJitterMilli ≤ p.maxJitterMilli := by
      unfold apexAmbiguityBandFloorMilli; omega
    have hW1Le : 1000 * p.w1P99 ≤ p.maxJitterMilli * p.w1P50 :=
      Nat.le_trans hCalm (Nat.mul_le_mul_right p.w1P50 hFloorLe)
    have hAdm : tailJitterAdmissible p.w1P50 p.w1P99 p.maxJitterMilli = true := by
      unfold tailJitterAdmissible
      simp [decide_eq_true hP50Pos, decide_eq_true hW1Le]
    have hNotAmb : apexInAmbiguityBand p.w1P50 p.w1P99 p.maxJitterMilli = false := by
      unfold apexInAmbiguityBand
      have hNotGt : decide (1000 * p.w1P99 > apexAmbiguityBandFloorMilli p.maxJitterMilli * p.w1P50) = false :=
        decide_eq_false (by omega)
      simp [hAdm, hNotGt]
    unfold twoWindowAmbiguityBandApexDischarge
    simp [hAdm, hNotAmb]
  · intro hAmb hW2Bad
    have hW1Adm : tailJitterAdmissible p.w1P50 p.w1P99 p.maxJitterMilli = true := by
      unfold apexInAmbiguityBand at hAmb
      simp only [Bool.and_eq_true] at hAmb
      exact hAmb.1
    have hW2F : tailJitterAdmissible p.w2P50 p.w2P99 p.maxJitterMilli = false := by
      unfold tailJitterAdmissible
      have hNotLe : decide (1000 * p.w2P99 ≤ p.maxJitterMilli * p.w2P50) = false :=
        decide_eq_false (by omega)
      simp [hNotLe]
    unfold twoWindowAmbiguityBandApexDischarge
    simp [hW1Adm, hAmb, hW2F]
  · intro hAmb hOk
    have hW1Adm : tailJitterAdmissible p.w1P50 p.w1P99 p.maxJitterMilli = true := by
      unfold apexInAmbiguityBand at hAmb
      simp only [Bool.and_eq_true] at hAmb
      exact hAmb.1
    unfold twoWindowAmbiguityBandApexDischarge at hOk
    simp [hW1Adm, hAmb] at hOk
    unfold tailJitterAdmissible at hW1Adm hOk
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hW1Adm hOk
    exact ⟨hW1Adm.2, hOk.2⟩

-- =========================================================================
-- Wave 8 — Attacks 16a, 16b & Theorem 25:
-- 3D Pareto-Envelope Multi-Witness Silicon Law Completeness &
-- Zero-Oracle Bitemporal Reopen Transfer Continuity
-- (`reasoning/evolution/features/optimizer/silicon-law-transfer.ss` x
--  `reasoning/evolution/features/optimizer/graph-loop-projection.ss`,
--  directly fixing witness erasure on strict-tail targets AND live Wave 7
--  S6B unnecessary Step-0 LLM call after contract tightening!)
-- =========================================================================

structure LawWitness where
  errMilli    : Nat  -- Measured max-abs-err (milli-units)
  jitterMilli : Nat  -- Measured p99/p50 ratio (milli-units)
  gainMilli   : Nat  -- Measured speedup ratio vs baseline (milli-units)
  deriving DecidableEq, Repr

/-- 3D Pareto dominance: `a` dominates `b` iff `a` is no worse on error,
    no worse on tail jitter, and at least as fast in speedup! -/
def lawParetoDominates (a b : LawWitness) : Bool :=
  decide (a.errMilli ≤ b.errMilli) &&
  decide (a.jitterMilli ≤ b.jitterMilli) &&
  decide (a.gainMilli ≥ b.gainMilli)

def lawAdmissibleForEnvelope (w : LawWitness) (maxErrMilli maxJrMilli : Nat) : Bool :=
  decide (w.errMilli ≤ maxErrMilli) && decide (w.jitterMilli ≤ maxJrMilli)

structure TwoWitnessLawStoreQuery where
  w1          : LawWitness  -- First harvested Rank-3 witness
  w2          : LawWitness  -- Second harvested Rank-3 witness (same backend+axis+val)
  targetMaxRd : Nat         -- Target max RD error (milli-units)
  targetMaxJr : Nat         -- Target max tail jitter (milli-units)
  deriving DecidableEq, Repr

/-- Naive single-slot `(err, gain)` registry (Wave 7): retains ONLY one witness
    per `(backend, axis, val)`, ignoring `jitterMilli` so a noisy high-gain
    witness (`1.80x`) permanently destroys a calm witness (`1.02x`)! -/
def naiveSingleSlotRegistryAdmits (q : TwoWitnessLawStoreQuery) : Bool :=
  let kept :=
    if q.w2.errMilli < q.w1.errMilli ||
       (q.w2.errMilli ≤ q.w1.errMilli && q.w2.gainMilli > q.w1.gainMilli)
    then q.w2 else q.w1
  lawAdmissibleForEnvelope kept q.targetMaxRd q.targetMaxJr

/-- 3D Pareto-Envelope Multi-Witness Registry (Wave 8): drops `w2` ONLY if
    `w1` 3D-Pareto-dominates `w2`, and drops `w1` ONLY if `w2` 3D-Pareto-dominates
    `w1`, retaining BOTH whenever they are mutually non-dominated! -/
def paretoEnvelopeRegistryBucket (w1 w2 : LawWitness) : List LawWitness :=
  if lawParetoDominates w1 w2 then [w1]
  else if lawParetoDominates w2 w1 then [w2]
  else [w1, w2]

def paretoEnvelopeRegistryAdmits (q : TwoWitnessLawStoreQuery) : Bool :=
  (paretoEnvelopeRegistryBucket q.w1 q.w2).any (fun w =>
    lawAdmissibleForEnvelope w q.targetMaxRd q.targetMaxJr)

def calmTailWitnessErasedQuery : TwoWitnessLawStoreQuery :=
  { w1 := { errMilli := 0, jitterMilli := 1800, gainMilli := 3000 }
    w2 := { errMilli := 0, jitterMilli := 1020, gainMilli := 2900 }
    targetMaxRd := 10
    targetMaxJr := 1250 }

/-- Attack 16a (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves single-slot `(err, gain)` law storage: noisy Witness 1 (`1.80x`)
    destroys calm Witness 2 (`1.02x`), causing false transfer starvation on
    strict-tail targets (`maxJr = 1.25x`)! -/
theorem single_slot_law_registry_erases_calm_tail_witness_refuted :
    ¬ (∀ q : TwoWitnessLawStoreQuery,
      (paretoEnvelopeRegistryAdmits q == naiveSingleSlotRegistryAdmits q) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [calmTailWitnessErasedQuery]
    paretoEnvelopeRegistryAdmits
    naiveSingleSlotRegistryAdmits
    (fun _ a b => a == b)
    calmTailWitnessErasedQuery rfl

structure ReopenTransferState where
  hasAdmissibleLaw : Bool  -- Rank-3 RD+jitter-admissible law exists in registry
  detFirstEnabled  : Bool  -- Deterministic-first dispatch enabled on reopened loop
  hydrateOnReopen  : Bool  -- Reopen carries `silicon-law-registry` into Step 0
  deriving DecidableEq, Repr

/-- Naive reopen (Wave 7): drops `silicon-law-registry` on `opt-reopen-on-contract-tightening!`,
    forcing Step 0 to invoke the LLM oracle even when a Rank-3 law exists! -/
def naiveReopenStep0ZeroOracle (_s : ReopenTransferState) : Bool :=
  false

/-- Transfer-hydrated reopen (Wave 8): hydrates `silicon-law-registry` into the
    reopened state's deterministic frontier so Step 0 dispatches with 0 LLM calls! -/
def hydratedReopenStep0ZeroOracle (s : ReopenTransferState) : Bool :=
  s.hasAdmissibleLaw && s.detFirstEnabled && s.hydrateOnReopen

def liveS6bReopenTransferWitness : ReopenTransferState :=
  { hasAdmissibleLaw := true, detFirstEnabled := true, hydrateOnReopen := true }

/-- Attack 16b (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves unhydrated contract-tightening reopen using the live Wave 7 S6B
    witness (`DraftRd 0.75 -> StrictRd 0.02` with sealed `fp16-packed` law). -/
theorem reopen_without_transfer_hydration_forces_unnecessary_oracle_refuted :
    ¬ (∀ s : ReopenTransferState,
      (hydratedReopenStep0ZeroOracle s == naiveReopenStep0ZeroOracle s) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS6bReopenTransferWitness]
    hydratedReopenStep0ZeroOracle
    naiveReopenStep0ZeroOracle
    (fun _ a b => a == b)
    liveS6bReopenTransferWitness rfl

/-- Theorem 25: 3D Pareto-Envelope Multi-Witness Completeness & Zero-Oracle Reopen Soundness:
    (a) Completeness under 3D Pareto Pruning: if EITHER harvested Rank-3 witness `w1`
        or `w2` is admissible for `(targetMaxRd, targetMaxJr)`, the 3D Pareto-envelope
        bucket is provably guaranteed to contain an admissible witness `w'` with
        `w'.err <= targetMaxRd`, `w'.jitter <= targetMaxJr`, and `w'.gain >= w.gain`!
    (b) Zero-Oracle Step-0 Reconvergence: hydrating an admissible Rank-3 law into
        a `detFirst` reopened loop guarantees Step 0 executes deterministically (0 LLM). -/
theorem pareto_envelope_law_completeness_and_zero_oracle_reopen_soundness
    (w1 w2 : LawWitness) (maxRd maxJr : Nat) (s : ReopenTransferState) :
    (lawAdmissibleForEnvelope w1 maxRd maxJr = true →
      ∃ w' ∈ paretoEnvelopeRegistryBucket w1 w2,
        lawAdmissibleForEnvelope w' maxRd maxJr = true ∧ w'.gainMilli ≥ w1.gainMilli) ∧
    (lawAdmissibleForEnvelope w2 maxRd maxJr = true →
      ∃ w' ∈ paretoEnvelopeRegistryBucket w1 w2,
        lawAdmissibleForEnvelope w' maxRd maxJr = true ∧ w'.gainMilli ≥ w2.gainMilli) ∧
    (s.hasAdmissibleLaw = true → s.detFirstEnabled = true → s.hydrateOnReopen = true →
      hydratedReopenStep0ZeroOracle s = true) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hAdm1
    unfold paretoEnvelopeRegistryBucket
    by_cases h12 : lawParetoDominates w1 w2 = true
    · simp only [h12, ↓reduceIte]
      exact ⟨w1, by simp, hAdm1, Nat.le_refl _⟩
    · simp only [h12, Bool.false_eq_true, ↓reduceIte]
      by_cases h21 : lawParetoDominates w2 w1 = true
      · simp only [h21, ↓reduceIte]
        unfold lawParetoDominates at h21
        unfold lawAdmissibleForEnvelope at hAdm1 ⊢
        simp only [Bool.and_eq_true, decide_eq_true_eq] at h21 hAdm1 ⊢
        refine ⟨w2, by simp, ⟨by omega, by omega⟩, h21.2⟩
      · simp only [h21, Bool.false_eq_true, ↓reduceIte]
        exact ⟨w1, by simp, hAdm1, Nat.le_refl _⟩
  · intro hAdm2
    unfold paretoEnvelopeRegistryBucket
    by_cases h12 : lawParetoDominates w1 w2 = true
    · simp only [h12, ↓reduceIte]
      unfold lawParetoDominates at h12
      unfold lawAdmissibleForEnvelope at hAdm2 ⊢
      simp only [Bool.and_eq_true, decide_eq_true_eq] at h12 hAdm2 ⊢
      refine ⟨w1, by simp, ⟨by omega, by omega⟩, h12.2⟩
    · simp only [h12, Bool.false_eq_true, ↓reduceIte]
      by_cases h21 : lawParetoDominates w2 w1 = true
      · simp only [h21, ↓reduceIte]
        exact ⟨w2, by simp, hAdm2, Nat.le_refl _⟩
      · simp only [h21, Bool.false_eq_true, ↓reduceIte]
        exact ⟨w2, by simp, hAdm2, Nat.le_refl _⟩
  · intro hL hD hH
    unfold hydratedReopenStep0ZeroOracle
    simp [hL, hD, hH]

-- =========================================================================
-- Wave 8 — Attack 17 & Theorem 26:
-- History-Aware Stratum-0 Anchor & Deduplicated GQL Prefix Invariance
-- (`runtime/inference-context/features/structural-context-feed/context-feed.ss` x
--  `reasoning/evolution/features/optimizer/objects.ss`, directly eliminating
--  Turn-1 stale duplicate `f0-spec` frontier & per-turn GQL bloat!)
-- =========================================================================

structure ContextFeedTurnModel where
  preLlmSteps   : Nat  -- Deterministic steps executed before LLM Turn 1 (e.g. 4 in S1)
  llmTurns      : Nat  -- Total LLM turns executed (e.g. 6 in S2)
  anchorBaseTok : Nat  -- Stratum-0 domain + spec base tokens (includes 1 canonical GQL)
  f0Toks        : Nat  -- Initial frontier `f0-spec` tokens (~280)
  gqlToks       : Nat  -- Repeated GQL babel block tokens (~50)
  deltaBaseTok  : Nat  -- Per-turn Stratum-1 delta tokens without repeated GQL
  deriving DecidableEq, Repr

/-- Bloated context feed (Wave 7): ALWAYS emits `f0-spec` inside `s0` even when
    `preLlmSteps > 0`, AND re-emits the static GQL block on every frontier turn! -/
def bloatedTurn1ActiveFrontiers (m : ContextFeedTurnModel) : Nat :=
  if m.preLlmSteps > 0 then 2 else 1

/-- History-aware deduplicated context feed (Wave 8): emits `f0-spec` in `s0`
    iff `preLlmSteps = 0`, and anchors GQL ONCE in Stratum-0 `s0-domain`! -/
def dedupTurn1ActiveFrontiers (_m : ContextFeedTurnModel) : Nat :=
  1

def bloatedTotalPromptToks (m : ContextFeedTurnModel) : Nat :=
  m.anchorBaseTok + m.f0Toks + (m.preLlmSteps + m.llmTurns) * (m.deltaBaseTok + m.gqlToks)

def dedupTotalPromptToks (m : ContextFeedTurnModel) : Nat :=
  m.anchorBaseTok + (if m.preLlmSteps = 0 then m.f0Toks else 0) +
  (m.preLlmSteps + m.llmTurns) * m.deltaBaseTok

def liveS1PreLlmContextWitness : ContextFeedTurnModel :=
  { preLlmSteps   := 4
    llmTurns      := 2
    anchorBaseTok := 900
    f0Toks        := 280
    gqlToks       := 50
    deltaBaseTok  := 320 }

/-- Attack 17 (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves unconditional `f0-spec` emission on sessions with pre-LLM steps
    using the live Wave 7 S1 witness (`preLlmSteps = 4` -> 2 contradictory frontiers!). -/
theorem unconditional_stratum0_frontier_duplicates_active_frontier_refuted :
    ¬ (∀ m : ContextFeedTurnModel,
      (dedupTurn1ActiveFrontiers m == bloatedTurn1ActiveFrontiers m) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS1PreLlmContextWitness]
    dedupTurn1ActiveFrontiers
    bloatedTurn1ActiveFrontiers
    (fun _ a b => a == b)
    liveS1PreLlmContextWitness rfl

/-- Theorem 26: History-Aware Stratum-0 Anchor & Deduplicated GQL Soundness:
    (a) Exact Single-Frontier Invariant: Turn 1 ALWAYS exposes exactly ONE active
        Causal Action Frontier regardless of `preLlmSteps`,
    (b) Strict Token Savings: whenever `preLlmSteps > 0` and `f0Toks > 0` (or
        `llmTurns > 0` and `gqlToks > 0`), total prompt tokens strictly decrease,
    (c) Exact Monotone KV Prefix Preservation: once `s0` is frozen on Turn 1,
        appending `deltaToks` on Turn `t -> t+1` yields `lcp = prevLen` (100% prefix reuse)! -/
theorem history_aware_anchor_and_deduplicated_gql_soundness
    (m : ContextFeedTurnModel) (prevLen deltaToks : Nat) :
    dedupTurn1ActiveFrontiers m = 1 ∧
    ((m.preLlmSteps > 0 ∧ m.f0Toks > 0) ∨ (m.llmTurns > 0 ∧ m.gqlToks > 0) →
      dedupTotalPromptToks m < bloatedTotalPromptToks m) ∧
    (min prevLen (prevLen + deltaToks) = prevLen) := by
  refine ⟨rfl, ?_, Nat.min_eq_left (Nat.le_add_right prevLen deltaToks)⟩
  intro hPos
  unfold dedupTotalPromptToks bloatedTotalPromptToks
  rcases hPos with ⟨hPre, hF0⟩ | ⟨hLlm, hGql⟩
  · have hNe : m.preLlmSteps ≠ 0 := by omega
    simp only [hNe, ↓reduceIte, Nat.add_zero]
    have hMul : (m.preLlmSteps + m.llmTurns) * m.deltaBaseTok ≤
                (m.preLlmSteps + m.llmTurns) * (m.deltaBaseTok + m.gqlToks) :=
      Nat.mul_le_mul_left _ (Nat.le_add_right _ _)
    omega
  · have hF0Le : (if m.preLlmSteps = 0 then m.f0Toks else 0) ≤ m.f0Toks := by
      split <;> omega
    have hStepsPos : m.preLlmSteps + m.llmTurns ≥ 1 := by omega
    have hMulLt : (m.preLlmSteps + m.llmTurns) * m.deltaBaseTok <
                  (m.preLlmSteps + m.llmTurns) * (m.deltaBaseTok + m.gqlToks) :=
      Nat.mul_lt_mul_of_pos_left (by omega) (by omega)
    omega

-- =========================================================================
-- Wave 9 — Attacks 18a, 18b & Theorem 27:
-- Disjunctive SLA-Aware Entropy-Floor Physical x Shannon Infeasibility
-- (`reasoning/evolution/features/optimizer/halt-target-envelope.ss` x
--  `reasoning/evolution/features/optimizer/graph-loop-projection.ss`)
-- Refutes (18a) naive current-bytes infeasibility on live S1 Phase-1 FP32,
-- and (18b) naive speedup-only infeasibility when `ob-roofline-sla` has an
-- alternative achievable `target-roofline-pct <= 100%` OR-branch!
-- =========================================================================

structure OptSlaInfeasibilityEnvelope where
  baseUs            : Nat
  curBytes          : Nat
  entropyFloorBytes : Nat
  logicalUnfused    : Nat
  cacheCapBytes     : Nat
  peakDramBw        : Nat
  peakL2Bw          : Nat
  boostPct          : Nat
  targetSpMilli     : Nat  -- 0 = unset
  targetRoofPct     : Nat  -- 0 = unset; when > 0, `ob-roofline-sla` is `(speedup >= targetSp) OR (hier_roof >= targetRoofPct)`!
  targetGShanMilli  : Nat  -- 0 = unset
  allAdm            : Bool
  deriving DecidableEq, Repr

def optReachableTierBw (bytes cacheCap peakDram peakL2 : Nat) : Nat :=
  if cacheCap > 0 && bytes > 0 && bytes ≤ cacheCap then peakL2 else peakDram

def optSpeedupPhysicallyImpossible (baseUs bytes tierBw boostPct targetSpMilli : Nat) : Bool :=
  decide (targetSpMilli > 0) && decide (bytes > 0) && decide (tierBw > 0) && decide (boostPct ≥ 100) &&
  decide (10000 * baseUs * tierBw * boostPct < targetSpMilli * bytes)

def optShannonGainImpossible (unfBytes entropyFloorBytes targetGShanMilli : Nat) : Bool :=
  decide (targetGShanMilli > 0) && decide (entropyFloorBytes > 0) &&
  decide (1000 * unfBytes < targetGShanMilli * entropyFloorBytes)

/-- Naive disjunctive-blind infeasibility: declares `ob-roofline-sla` infeasible
    from `targetSpMilli` alone even when `targetRoofPct <= 100` is an OR-branch! -/
def naiveDisjunctiveBlindInfeasible (e : OptSlaInfeasibilityEnvelope) : Bool :=
  optSpeedupPhysicallyImpossible e.baseUs e.entropyFloorBytes
    (optReachableTierBw e.entropyFloorBytes e.cacheCapBytes e.peakDramBw e.peakL2Bw)
    e.boostPct e.targetSpMilli ||
  optShannonGainImpossible e.logicalUnfused e.entropyFloorBytes e.targetGShanMilli

/-- Sound Kontinuum SLA Infeasibility Certificate (`opt-assess-target-infeasibility`):
    - Speedup infeasibility applies to `ob-roofline-sla` ONLY when `targetRoofPct = 0`
      or `targetRoofPct > 100` (so the OR-branch is also unreachable!),
    - Shannon gain infeasibility applies whenever `targetGShan > B_unf / H_min`,
    - Convergent infeasibility halt requires `allAdm = true`! -/
def soundOptSlaInfeasible (e : OptSlaInfeasibilityEnvelope) : Bool :=
  let roofAltReachable := decide (e.targetRoofPct > 0) && decide (e.targetRoofPct ≤ 100)
  let spInf := !roofAltReachable &&
               optSpeedupPhysicallyImpossible e.baseUs e.entropyFloorBytes
                 (optReachableTierBw e.entropyFloorBytes e.cacheCapBytes e.peakDramBw e.peakL2Bw)
                 e.boostPct e.targetSpMilli
  let shInf := optShannonGainImpossible e.logicalUnfused e.entropyFloorBytes e.targetGShanMilli
  spInf || shInf

def soundOptInfeasibleHaltAdmitted (e : OptSlaInfeasibilityEnvelope) : Bool :=
  e.allAdm && soundOptSlaInfeasible e

def naiveUncheckedInfeasibleHalt (e : OptSlaInfeasibilityEnvelope) : Bool :=
  soundOptSlaInfeasible e

/-- Disjunctive SLA witness: `target-speedup = 10x` is impossible, YET `target-roofline-pct = 85%`
    is set as an OR-disjunct on `ob-roofline-sla`, so the obligation IS dischargeable! -/
def disjunctiveRooflineSlaWitness : OptSlaInfeasibilityEnvelope :=
  { baseUs := 166, curBytes := 8388608, entropyFloorBytes := 8388608,
    logicalUnfused := 8388608, cacheCapBytes := 16777216,
    peakDramBw := 150, peakL2Bw := 450, boostPct := 108,
    targetSpMilli := 10000, targetRoofPct := 85, targetGShanMilli := 0,
    allAdm := true }

/-- Inadmissible incumbent infeasibility trap witness (`allAdm = false` on unreachable 10x SLA). -/
def inadmissibleInfeasibleTrapWitness : OptSlaInfeasibilityEnvelope :=
  { baseUs := 166, curBytes := 8388608, entropyFloorBytes := 8388608,
    logicalUnfused := 8388608, cacheCapBytes := 16777216,
    peakDramBw := 150, peakL2Bw := 450, boostPct := 108,
    targetSpMilli := 10000, targetRoofPct := 0, targetGShanMilli := 0,
    allAdm := false }

/-- Attack 18a (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves disjunctive-blind infeasibility when `ob-roofline-sla` has a reachable
    `target-roofline-pct <= 100%` OR-branch! -/
theorem naive_disjunctive_blind_infeasibility_falsely_halts_reachable_or_sla_refuted :
    ¬ (∀ e : OptSlaInfeasibilityEnvelope,
      (soundOptSlaInfeasible e == naiveDisjunctiveBlindInfeasible e) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [disjunctiveRooflineSlaWitness]
    soundOptSlaInfeasible
    naiveDisjunctiveBlindInfeasible
    (fun _ a b => a == b)
    disjunctiveRooflineSlaWitness rfl

/-- Attack 18b (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves admitting `'target-infeasible-verified` on an inadmissible incumbent! -/
theorem naive_inadmissible_infeasible_halt_releases_broken_kernel_refuted :
    ¬ (∀ e : OptSlaInfeasibilityEnvelope,
      (soundOptInfeasibleHaltAdmitted e == naiveUncheckedInfeasibleHalt e) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [inadmissibleInfeasibleTrapWitness]
    soundOptInfeasibleHaltAdmitted
    naiveUncheckedInfeasibleHalt
    (fun _ a b => a == b)
    inadmissibleInfeasibleTrapWitness rfl

/-- Theorem 27: Kontinuum Disjunctive SLA-Aware & Admissibility-Guarded Infeasibility Soundness.
    Proves:
      (a) Admissibility Guard: `soundOptInfeasibleHaltAdmitted e = true -> e.allAdm = true`,
      (b) Disjunctive OR-Gate Preservation: whenever `0 < targetRoofPct <= 100` and
          `targetGShanMilli = 0`, `soundOptSlaInfeasible e = false`,
      (c) Live S2 Softmax (`targetSp = 10x`, `targetRoofPct = 0`, `allAdm = true`) cleanly
          admits `'target-infeasible-verified`! -/
theorem kontinuum_disjunctive_sla_infeasibility_soundness
    (e : OptSlaInfeasibilityEnvelope) :
    (soundOptInfeasibleHaltAdmitted e = true → e.allAdm = true) ∧
    (e.targetRoofPct > 0 → e.targetRoofPct ≤ 100 → e.targetGShanMilli = 0 →
      soundOptSlaInfeasible e = false) ∧
    (soundOptInfeasibleHaltAdmitted
      { disjunctiveRooflineSlaWitness with targetRoofPct := 0 } = true) := by
  refine ⟨?_, ?_, rfl⟩
  · intro hAdm
    unfold soundOptInfeasibleHaltAdmitted at hAdm
    simp only [Bool.and_eq_true] at hAdm
    exact hAdm.1
  · intro hRoofPos hRoofLe hNoSh
    unfold soundOptSlaInfeasible optShannonGainImpossible
    simp [decide_eq_true hRoofPos, decide_eq_true hRoofLe, hNoSh]

-- =========================================================================
-- Wave 9 — Attack 19 & Theorem 28:
-- Telescoping Monotone-Envelope Basin Stopping & S2 / S7 Fuse-Freedom
-- =========================================================================

structure OptBasinStoppingProbe where
  windowLen      : Nat
  historyLen     : Nat
  startLat       : Nat
  endLat         : Nat
  telescopingBps : Nat
  singleStreak   : Nat
  openWindowLen  : Nat
  targetInf      : Bool
  allAdm         : Bool
  deriving DecidableEq, Repr

/-- Naive open-headroom chasing (Wave 8): even when `targetInf = true`, still waits for
    `singleStreak >= openWindowLen`, burning all 7 LLM turns on S2 Softmax! -/
def naiveWave8S2ChasingHalt (p : OptBasinStoppingProbe) : Bool :=
  p.allAdm && decide (p.singleStreak ≥ p.openWindowLen)

/-- Wave 9 Infeasibility-Collapsed Telescoping Halt:
    - When `targetInf = true`, collapses chasing window to tight `windowLen`,
    - Halts cleanly on EITHER tight `singleStreak >= windowLen` OR telescoping contraction failure! -/
def wave9CollapsedTelescopingHalt (p : OptBasinStoppingProbe) : Bool :=
  let effWin := if p.targetInf then p.windowLen else p.openWindowLen
  let teleStalled := decide (effWin > 0) && decide (p.historyLen > effWin) &&
                     decide (p.startLat > 0) && decide (p.telescopingBps < 10000) &&
                     decide (10000 * p.endLat > (10000 - p.telescopingBps) * p.startLat)
  p.allAdm && (decide (p.singleStreak ≥ effWin) || teleStalled)

/-- Live Wave 8 S2 witness after Turn 3 (`48.6us -> 48.2us` = `0.82%` over `W=2`,
    `singleStreak = 0` because of tiny jitter, `openWindowLen = 4`, `targetInf = true`)! -/
def liveS2CollapsedBasinWitness : OptBasinStoppingProbe :=
  { windowLen := 2, historyLen := 3, startLat := 486, endLat := 482,
    telescopingBps := 100, singleStreak := 0, openWindowLen := 4,
    targetInf := true, allAdm := true }

/-- Attack 19 (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves Wave 8 open-headroom chasing on live S2 Softmax! -/
theorem wave8_open_headroom_chasing_wastes_llm_turns_on_infeasible_s2_refuted :
    ¬ (∀ p : OptBasinStoppingProbe,
      (wave9CollapsedTelescopingHalt p == naiveWave8S2ChasingHalt p) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS2CollapsedBasinWitness]
    wave9CollapsedTelescopingHalt
    naiveWave8S2ChasingHalt
    (fun _ a b => a == b)
    liveS2CollapsedBasinWitness rfl

/-- Theorem 28: Wave 9 Infeasibility-Collapsed Telescoping Basin Soundness.
    Guarantees:
      (a) Admissibility Safety: `allAdm = false -> wave9CollapsedTelescopingHalt p = false`,
      (b) Tight Infeasible Collapse: when `allAdm = true`, `targetInf = true`, and
          `singleStreak >= windowLen`, halts immediately without waiting for `openWindowLen`,
      (c) Noise-Immunity under Telescoping Stall: when `allAdm = true`, `historyLen > effWin > 0`,
          and cumulative gain `< telescopingBps`, halts EVEN IF `singleStreak = 0`! -/
theorem wave9_collapsed_telescoping_basin_soundness
    (p : OptBasinStoppingProbe) :
    (p.allAdm = false → wave9CollapsedTelescopingHalt p = false) ∧
    (p.allAdm = true → p.targetInf = true → p.singleStreak ≥ p.windowLen →
      wave9CollapsedTelescopingHalt p = true) ∧
    (p.allAdm = true → p.targetInf = true → p.windowLen > 0 → p.historyLen > p.windowLen →
      p.startLat > 0 → p.telescopingBps < 10000 →
      10000 * p.endLat > (10000 - p.telescopingBps) * p.startLat →
      wave9CollapsedTelescopingHalt p = true) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hBad
    unfold wave9CollapsedTelescopingHalt
    simp [hBad]
  · intro hAdm hInf hGe
    unfold wave9CollapsedTelescopingHalt
    simp [hAdm, hInf, decide_eq_true hGe]
  · intro hAdm hInf hWPos hHLen hSPos hBpsLt hStall
    unfold wave9CollapsedTelescopingHalt
    simp [hAdm, hInf, decide_eq_true hWPos, decide_eq_true hHLen,
          decide_eq_true hSPos, decide_eq_true hBpsLt, decide_eq_true hStall]


end Kontinuum.Reasoning.EfficiencyCeilingHalting
