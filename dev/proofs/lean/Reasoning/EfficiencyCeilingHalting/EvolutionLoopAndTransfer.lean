/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
-/
import LeanPoo.Verification.AlgorithmicRefutation
import Reasoning.EfficiencyCeilingHalting.CoreBoundsAndCircuitBreaker

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting

-- =========================================================================
-- Attack 6 & Theorem 15: Live-GPU `mode-0-prefix` Surgical DReD Zombie-Slab
-- Eviction & Sibling/Anchor Preservation (`org-layer-slab-actuator.ss` x
-- `span-stream.ss`, directly fixing live S6B `dred_inv=0` zombie slab leak!)
-- =========================================================================

structure Mode0SlabEntry where
  sameDoc     : Bool
  inLiveSet   : Bool
  tokLen      : Nat
  matchedLcp  : Nat
  prefixMatch : Bool
  deriving DecidableEq, Repr

/-- Naive `mode-0-prefix` handler (old `span-stream.ss` line 374): NEVER evicts
    superseded Host-RAM `"EMKV2"` slabs when GPU live KV rewinds (`live_lcp < tokLen`),
    leaking retracted DraftRd slabs as ~300 MiB zombies (`dred_inv = 0`)! -/
def naiveMode0EvictsSlab (_e : Mode0SlabEntry) : Bool := false

/-- Surgical `mode-0-prefix` DReD eviction (`org-layer-evict-superseded-on-live-prefix!`):
    evicts ONLY slabs belonging to the same `doc-key` extending past `matchedLcp`
    whose digest is no longer in `liveSet` and whose `[0..matchedLcp]` prefix matches. -/
def surgicalMode0DredEvictsSlab (e : Mode0SlabEntry) : Bool :=
  e.sameDoc && !e.inLiveSet && decide (e.matchedLcp > 0) &&
  decide (e.tokLen > e.matchedLcp) && e.prefixMatch

def s6bContractTighteningZombieWitness : Mode0SlabEntry :=
  { sameDoc     := true
    inLiveSet   := false
    tokLen      := 1660
    matchedLcp  := 580
    prefixMatch := true }

/-- Attack 6 (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive `mode-0-prefix` DReD skipping using the exact live S6B
    contract-tightening rewind (`tokLen=1660 -> matchedLcp=580`). -/
theorem naive_mode0_rewind_leaks_zombie_slab_refuted :
    ¬ (∀ e : Mode0SlabEntry,
      (surgicalMode0DredEvictsSlab e == naiveMode0EvictsSlab e) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [s6bContractTighteningZombieWitness]
    surgicalMode0DredEvictsSlab
    naiveMode0EvictsSlab
    (fun _ a b => a == b)
    s6bContractTighteningZombieWitness rfl

/-- Theorem 15: Live-GPU `mode-0-prefix` Surgical DReD Eviction Soundness:
    (a) Every superseded zombie slab (`sameDoc`, `¬inLiveSet`, `0 < matchedLcp < tokLen`,
        `prefixMatch`) is IMMEDIATELY evicted (`true`),
    (b) Every sibling operator slab (`sameDoc = false`) is STRICTLY preserved (`false`),
    (c) Every shared Stratum-0 anchor or monotone append (`tokLen ≤ matchedLcp`) is
        STRICTLY preserved (`false`, ZERO spurious evictions!). -/
theorem mode0_surgical_dred_eviction_zero_zombie_and_sibling_preservation
    (e : Mode0SlabEntry) :
    (e.sameDoc = true → e.inLiveSet = false → e.matchedLcp > 0 →
      e.tokLen > e.matchedLcp → e.prefixMatch = true →
      surgicalMode0DredEvictsSlab e = true) ∧
    (e.sameDoc = false → surgicalMode0DredEvictsSlab e = false) ∧
    (e.tokLen ≤ e.matchedLcp → surgicalMode0DredEvictsSlab e = false) ∧
    (e.inLiveSet = true → surgicalMode0DredEvictsSlab e = false) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro hDoc hNotLive hPos hGt hPfx
    unfold surgicalMode0DredEvictsSlab
    have hD1 : decide (e.matchedLcp > 0) = true := decide_eq_true hPos
    have hD2 : decide (e.tokLen > e.matchedLcp) = true := decide_eq_true hGt
    simp [hDoc, hNotLive, hD1, hD2, hPfx]
  · intro hNoDoc; unfold surgicalMode0DredEvictsSlab; simp [hNoDoc]
  · intro hLe
    unfold surgicalMode0DredEvictsSlab
    have hD2 : decide (e.tokLen > e.matchedLcp) = false := decide_eq_false (by omega)
    simp [hD2]
  · intro hLive; unfold surgicalMode0DredEvictsSlab; simp [hLive]

-- =========================================================================
-- Attack 7 & Theorem 16: Epoch-Scoped Safety Fuse on Circuit-Breaker Reopen
-- (Directly Refutes Live S7 DOA `safety-fuse-tripped` when Epoch 0 ran >= fuse!)
-- =========================================================================

structure ReopenEpochFuseState where
  cumulativeSteps : Nat
  epochSteps      : Nat
  safetyFuseCap   : Nat
  deriving DecidableEq, Repr

def naiveCumulativeFuseTripped (st : ReopenEpochFuseState) : Bool :=
  decide (st.cumulativeSteps ≥ st.safetyFuseCap)

def epochScopedFuseTripped (st : ReopenEpochFuseState) : Bool :=
  decide (st.epochSteps ≥ st.safetyFuseCap)

def liveS7ReopenDoaWitness : ReopenEpochFuseState :=
  { cumulativeSteps := 10, epochSteps := 0, safetyFuseCap := 8 }

/-- Attack 7 (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves cumulative lifetime step fuses using the exact live S7 witness
    (`cumulativeSteps = 10`, `epochSteps = 0`, `safetyFuseCap = 8`). -/
theorem naive_cumulative_fuse_kills_reopened_epoch_refuted :
    ¬ (∀ st : ReopenEpochFuseState,
      (epochScopedFuseTripped st == naiveCumulativeFuseTripped st) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS7ReopenDoaWitness]
    epochScopedFuseTripped
    naiveCumulativeFuseTripped
    (fun _ a b => a == b)
    liveS7ReopenDoaWitness rfl

/-- Theorem 16: Epoch-Scoped Safety Fuse prevents DOA reopen starvation while
    preserving finite-step runaway protection in every epoch. -/
theorem epoch_scoped_fuse_prevents_reopen_doa_starvation
    (st : ReopenEpochFuseState) :
    (st.epochSteps = 0 → st.safetyFuseCap > 0 → epochScopedFuseTripped st = false) ∧
    (st.epochSteps ≥ st.safetyFuseCap → epochScopedFuseTripped st = true) := by
  refine ⟨?_, ?_⟩
  · intro hZ hP; unfold epochScopedFuseTripped; exact decide_eq_false (by omega)
  · intro hG; unfold epochScopedFuseTripped; exact decide_eq_true hG

-- =========================================================================
-- Attack 8 & Theorem 17: Headroom-Stratified Plateau Halting Soundness
-- (Refutes Live Wave 3b S1 False `zero-headroom-lyapunov-plateau` under
-- Open Theoretical Ceiling Headroom `effH = 0.286 > hEps = 0.02`!)
-- =========================================================================

inductive PlateauHaltOutcome where
  | continueExploring
  | haltZeroHeadroomPlateau
  | haltOpenHeadroomBasin
  | haltInadmissibleBlocked
  deriving DecidableEq, Repr

structure PlateauEvalState where
  allAdm           : Bool
  effHeadroomMilli : Nat
  headroomEpsMilli : Nat
  plateauStreak    : Nat
  plateauWindow    : Nat
  openPlateauWin   : Nat
  deriving DecidableEq, Repr

def naiveHeadroomBlindPlateau (st : PlateauEvalState) : PlateauHaltOutcome :=
  if st.allAdm &&
     ((decide (st.plateauStreak ≥ st.plateauWindow) && decide (st.effHeadroomMilli ≤ st.headroomEpsMilli)) ||
      decide (st.plateauStreak ≥ 2 * st.plateauWindow)) then
    .haltZeroHeadroomPlateau
  else if !st.allAdm && decide (st.plateauStreak ≥ 2 * st.plateauWindow) then
    .haltInadmissibleBlocked
  else
    .continueExploring

def headroomStratifiedPlateau (st : PlateauEvalState) : PlateauHaltOutcome :=
  if st.allAdm && decide (st.effHeadroomMilli ≤ st.headroomEpsMilli) &&
     decide (st.plateauStreak ≥ st.plateauWindow) then
    .haltZeroHeadroomPlateau
  else if st.allAdm && decide (st.effHeadroomMilli > st.headroomEpsMilli) &&
          decide (st.plateauStreak ≥ st.openPlateauWin) then
    .haltOpenHeadroomBasin
  else if !st.allAdm && decide (st.plateauStreak ≥ st.openPlateauWin) then
    .haltInadmissibleBlocked
  else
    .continueExploring

def liveS1OpenHeadroomWitness : PlateauEvalState :=
  { allAdm := true, effHeadroomMilli := 286, headroomEpsMilli := 20,
    plateauStreak := 4, plateauWindow := 2, openPlateauWin := 6 }

/-- Attack 8 (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive headroom-blind `2 * pWin` plateau halting using the exact
    live Wave 3b S1 witness (`effH=286m > hEps=20m`, `pStreak=4 < openPWin=6`). -/
theorem naive_headroom_blind_plateau_falsely_certifies_zero_headroom_refuted :
    ¬ (∀ st : PlateauEvalState,
      (headroomStratifiedPlateau st == naiveHeadroomBlindPlateau st) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS1OpenHeadroomWitness]
    headroomStratifiedPlateau
    naiveHeadroomBlindPlateau
    (fun _ a b => a == b)
    liveS1OpenHeadroomWitness rfl

/-- Theorem 17: Headroom-Stratified Plateau Soundness. -/
theorem headroom_stratified_plateau_soundness
    (st : PlateauEvalState) :
    (headroomStratifiedPlateau st = .haltZeroHeadroomPlateau →
      st.allAdm = true ∧ st.effHeadroomMilli ≤ st.headroomEpsMilli ∧
      st.plateauStreak ≥ st.plateauWindow) ∧
    (st.effHeadroomMilli > st.headroomEpsMilli → st.plateauStreak < st.openPlateauWin →
      headroomStratifiedPlateau st = .continueExploring) ∧
    (st.allAdm = true → st.effHeadroomMilli > st.headroomEpsMilli →
      st.plateauStreak ≥ st.openPlateauWin →
      headroomStratifiedPlateau st = .haltOpenHeadroomBasin) ∧
    (st.allAdm = false →
      headroomStratifiedPlateau st ≠ .haltZeroHeadroomPlateau ∧
      headroomStratifiedPlateau st ≠ .haltOpenHeadroomBasin) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro hZ
    unfold headroomStratifiedPlateau at hZ
    split at hZ
    · rename_i hCond
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hCond
      exact ⟨hCond.1.1, hCond.1.2, hCond.2⟩
    · split at hZ
      · cases hZ
      · split at hZ <;> cases hZ
  · intro hGt hLt
    unfold headroomStratifiedPlateau
    have hLeF : decide (st.effHeadroomMilli ≤ st.headroomEpsMilli) = false := decide_eq_false (by omega)
    have hOpF : decide (st.plateauStreak ≥ st.openPlateauWin) = false := decide_eq_false (by omega)
    simp [hLeF, hOpF]
  · intro hAdm hGt hGe
    unfold headroomStratifiedPlateau
    have hLeF : decide (st.effHeadroomMilli ≤ st.headroomEpsMilli) = false := decide_eq_false (by omega)
    have hGtT : decide (st.effHeadroomMilli > st.headroomEpsMilli) = true := decide_eq_true hGt
    have hOpT : decide (st.plateauStreak ≥ st.openPlateauWin) = true := decide_eq_true hGe
    simp [hAdm, hLeF, hGtT, hOpT]
  · intro hBad
    unfold headroomStratifiedPlateau
    cases decide (st.plateauStreak ≥ st.openPlateauWin) <;> simp [hBad]

-- =========================================================================
-- Attacks 9a, 9b, 9c & Theorem 18:
-- Evidence-Backed Fail-Closed Cross-Operator Rank-3 Silicon Law Transfer
-- (`reasoning/evolution/features/optimizer/silicon-law-transfer.ss`)
-- =========================================================================

structure SiliconLawTransferQuery where
  evidenceRank          : Nat   -- Rank-3 = machine-verified SHA-256 evidence seal
  hasSealDigest         : Bool
  lawBackendId          : Nat   -- e.g. 0 = apple-metal, 1 = ascend-npu
  targetBackendId       : Nat
  observedErrMilli      : Nat   -- e.g. 540 = q4-block32 (0.54), 10 = fp16 (0.01)
  targetRdBudgetMilli   : Nat   -- e.g. 20 = StrictRd (0.02), 750 = DraftRd (0.75)
  observedJitterMilli   : Nat   -- e.g. 1050 = 1.05x
  targetMaxJitterMilli  : Nat   -- e.g. 1500 = 1.50x
  inTargetDomain        : Bool
  notTaboo              : Bool
  empEvalPassed         : Bool  -- Live empirical evaluation + feasibility-first dominance
  deriving DecidableEq, Repr

/-- Naive backend-blind cross-operator transfer (ignores `lawBackendId == targetBackendId`). -/
def naiveBackendBlindTransfer (q : SiliconLawTransferQuery) : Bool :=
  decide (q.evidenceRank ≥ 3) && q.hasSealDigest &&
  decide (q.observedErrMilli ≤ q.targetRdBudgetMilli) &&
  decide (q.observedJitterMilli ≤ q.targetMaxJitterMilli) &&
  q.inTargetDomain && q.notTaboo

/-- Naive RD-blind cross-operator transfer (ignores Rate-Distortion error budget). -/
def naiveRdBlindTransfer (q : SiliconLawTransferQuery) : Bool :=
  decide (q.evidenceRank ≥ 3) && q.hasSealDigest &&
  decide (q.lawBackendId == q.targetBackendId) &&
  decide (q.observedJitterMilli ≤ q.targetMaxJitterMilli) &&
  q.inTargetDomain && q.notTaboo

/-- Naive blind promotion bypass (promotes transferred prior without empirical evaluation). -/
def naiveBlindTransferPromotes (q : SiliconLawTransferQuery) : Bool :=
  decide (q.lawBackendId == q.targetBackendId) &&
  decide (q.observedErrMilli ≤ q.targetRdBudgetMilli) &&
  q.inTargetDomain && q.notTaboo

/-- Fail-Closed Candidate Admission Gate (`silicon-law-admissible-for-target?`):
    admits a stored law ONLY as a frontier candidate prior (NEVER pre-promoted!). -/
def failClosedSiliconLawCandidateAdmitted (q : SiliconLawTransferQuery) : Bool :=
  decide (q.evidenceRank ≥ 3) && q.hasSealDigest &&
  decide (q.lawBackendId == q.targetBackendId) &&
  decide (q.observedErrMilli ≤ q.targetRdBudgetMilli) &&
  decide (q.observedJitterMilli ≤ q.targetMaxJitterMilli) &&
  q.inTargetDomain && q.notTaboo

/-- Fail-Closed Promotion Gate: requires BOTH candidate admission AND live empirical
    evaluation + feasibility-first dominance (`empEvalPassed = true`)! -/
def failClosedSiliconLawPromoted (q : SiliconLawTransferQuery) : Bool :=
  failClosedSiliconLawCandidateAdmitted q && q.empEvalPassed

def ascendToMetalContaminationWitness : SiliconLawTransferQuery :=
  { evidenceRank := 3, hasSealDigest := true,
    lawBackendId := 1, targetBackendId := 0,
    observedErrMilli := 0, targetRdBudgetMilli := 150,
    observedJitterMilli := 1000, targetMaxJitterMilli := 1500,
    inTargetDomain := true, notTaboo := true, empEvalPassed := true }

def draftToStrictRdBreachWitness : SiliconLawTransferQuery :=
  { evidenceRank := 3, hasSealDigest := true,
    lawBackendId := 0, targetBackendId := 0,
    observedErrMilli := 540, targetRdBudgetMilli := 20,
    observedJitterMilli := 1080, targetMaxJitterMilli := 1500,
    inTargetDomain := true, notTaboo := true, empEvalPassed := true }

def unsealedUnmeasuredBypassWitness : SiliconLawTransferQuery :=
  { evidenceRank := 1, hasSealDigest := false,
    lawBackendId := 0, targetBackendId := 0,
    observedErrMilli := 0, targetRdBudgetMilli := 150,
    observedJitterMilli := 1000, targetMaxJitterMilli := 1500,
    inTargetDomain := true, notTaboo := true, empEvalPassed := false }

/-- Attack 9a (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves backend-blind transfer using the Ascend 910C -> Apple Metal 3 witness. -/
theorem naive_cross_backend_transfer_contaminates_target_refuted :
    ¬ (∀ q : SiliconLawTransferQuery,
      (failClosedSiliconLawCandidateAdmitted q == naiveBackendBlindTransfer q) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [ascendToMetalContaminationWitness]
    failClosedSiliconLawCandidateAdmitted
    naiveBackendBlindTransfer
    (fun _ a b => a == b)
    ascendToMetalContaminationWitness rfl

/-- Attack 9b (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves RD-blind transfer using the live S6A->S6B `q4-block32` (`540m > 20m`) witness. -/
theorem naive_rd_blind_transfer_breaches_strict_contract_refuted :
    ¬ (∀ q : SiliconLawTransferQuery,
      (failClosedSiliconLawCandidateAdmitted q == naiveRdBlindTransfer q) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [draftToStrictRdBreachWitness]
    failClosedSiliconLawCandidateAdmitted
    naiveRdBlindTransfer
    (fun _ a b => a == b)
    draftToStrictRdBreachWitness rfl

/-- Attack 9c (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves unsealed low-rank / unmeasured blind promotion bypass. -/
theorem naive_unsealed_or_unmeasured_transfer_bypass_refuted :
    ¬ (∀ q : SiliconLawTransferQuery,
      (failClosedSiliconLawPromoted q == naiveBlindTransferPromotes q) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [unsealedUnmeasuredBypassWitness]
    failClosedSiliconLawPromoted
    naiveBlindTransferPromotes
    (fun _ a b => a == b)
    unsealedUnmeasuredBypassWitness rfl

/-- Theorem 18: Fail-Closed Cross-Operator Rank-3 Silicon Law Transfer Soundness.
    Every admitted candidate prior is guaranteed to be:
      (a) Rank-3 machine-verified & SHA-256 sealed (`evidenceRank ≥ 3 ∧ hasSealDigest`),
      (b) Strictly backend-identical (`lawBackendId = targetBackendId`),
      (c) Rate-Distortion & Tail-Jitter envelope compatible (`err ≤ rdBudget ∧ jitter ≤ maxJitter`),
      (d) In target axis domain and non-taboo,
      (e) NEVER promoted without live empirical verification (`empEvalPassed = true`)! -/
theorem fail_closed_cross_operator_silicon_law_transfer_soundness
    (q : SiliconLawTransferQuery) :
    (failClosedSiliconLawCandidateAdmitted q = true →
      q.evidenceRank ≥ 3 ∧ q.hasSealDigest = true ∧
      q.lawBackendId = q.targetBackendId ∧
      q.observedErrMilli ≤ q.targetRdBudgetMilli ∧
      q.observedJitterMilli ≤ q.targetMaxJitterMilli ∧
      q.inTargetDomain = true ∧ q.notTaboo = true) ∧
    (failClosedSiliconLawPromoted q = true →
      failClosedSiliconLawCandidateAdmitted q = true ∧ q.empEvalPassed = true) := by
  refine ⟨?_, ?_⟩
  · intro hAdm
    unfold failClosedSiliconLawCandidateAdmitted at hAdm
    simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdm
    exact ⟨hAdm.1.1.1.1.1.1, hAdm.1.1.1.1.1.2, hAdm.1.1.1.1.2,
           hAdm.1.1.1.2, hAdm.1.1.2, hAdm.1.2, hAdm.2⟩
  · intro hProm
    unfold failClosedSiliconLawPromoted at hProm
    simp only [Bool.and_eq_true] at hProm
    exact hProm

-- =========================================================================
-- Attacks 10a, 10b, 10c & Theorem 19:
-- Median-of-3 Near-Ceiling Confirmation & Nearest-Rank Upper-Tail Soundness
-- (`reasoning/evolution/features/optimizer/graph-loop-projection.ss`,
-- directly fixing live Wave 4 S4 `safety-fuse-tripped` at 97.72% DRAM!)
-- =========================================================================

def median3 (a b c : Nat) : Nat :=
  if a ≤ b then
    if b ≤ c then b else if a ≤ c then c else a
  else
    if a ≤ c then a else if b ≤ c then c else b

def max3 (a b c : Nat) : Nat :=
  max a (max b c)

structure CeilingConfirmProbe where
  h1       : Nat  -- Probe 1 observed ceiling headroom (milli-units)
  h2       : Nat  -- Probe 2 observed ceiling headroom (milli-units)
  h3       : Nat  -- Probe 3 observed ceiling headroom (milli-units)
  eps      : Nat  -- Ceiling saturation epsilon (e.g. 100 = 0.10)
  err1     : Nat  -- Probe 1 observed RD error (milli-units)
  err2     : Nat  -- Probe 2 observed RD error (milli-units)
  err3     : Nat  -- Probe 3 observed RD error (milli-units)
  rdBudget : Nat  -- Spec RD error budget (milli-units)
  deriving DecidableEq, Repr

/-- Naive single-probe ceiling check: misses true ceiling whenever Probe 1
    suffers a transient GPU contention spike (`h1 = 172m > 100m`), causing S4
    to loop until `safety-fuse-tripped` despite 97.72% steady-state DRAM! -/
def naiveSingleProbeCeiling (p : CeilingConfirmProbe) : Bool :=
  decide (p.h1 ≤ p.eps) && decide (p.err1 ≤ p.rdBudget)

/-- Naive min-of-3 ceiling check: falsely certifies theoretical ceiling when a
    single lucky cache/timer glitch (`h1 = 20m`) occurs on an unsaturated kernel! -/
def naiveMinOfThreeCeiling (p : CeilingConfirmProbe) : Bool :=
  decide (min p.h1 (min p.h2 p.h3) ≤ p.eps) && decide (p.err1 ≤ p.rdBudget)

/-- Median-of-3 Near-Ceiling Confirmation with Fail-Closed Max-Error Aggregation:
    uses exact order-statistic median (`median3`) for latency headroom AND
    worst-case `max3` for RD admissibility! -/
def median3CeilingConfirmed (p : CeilingConfirmProbe) : Bool :=
  decide (median3 p.h1 p.h2 p.h3 ≤ p.eps) &&
  decide (max3 p.err1 p.err2 p.err3 ≤ p.rdBudget)

/-- Old `%glp-percentile` floor formula `(floor (0.99 * (n - 1)))`: on `n = 3`,
    computes `198 / 100 = 1`, silently collapsing `p99` onto `p50` (median)! -/
def naiveFloorP99Idx (n : Nat) : Nat :=
  (99 * (n - 1)) / 100

/-- Nearest-Rank Upper-Tail Percentile index `ceil(0.99 * n) - 1`: on `n = 3`,
    computes `2` (the exact conservative worst-case upper tail `max3`)! -/
def nearestRankP99Idx (n : Nat) : Nat :=
  if n = 0 then 0 else min (n - 1) (((99 * n + 99) / 100) - 1)

def s4ContentionSpikeWitness : CeilingConfirmProbe :=
  { h1 := 172, h2 := 23, h3 := 25, eps := 100,
    err1 := 0, err2 := 0, err3 := 0, rdBudget := 1 }

def optimisticGlitchWitness : CeilingConfirmProbe :=
  { h1 := 20, h2 := 254, h3 := 260, eps := 100,
    err1 := 0, err2 := 0, err3 := 0, rdBudget := 1 }

/-- Attack 10a (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive single-probe ceiling detection using the live S4 contention
    spike witness (`h1=172m, h2=23m, h3=25m, eps=100m`). -/
theorem naive_single_probe_misses_true_ceiling_under_contention_refuted :
    ¬ (∀ p : CeilingConfirmProbe,
      (median3CeilingConfirmed p == naiveSingleProbeCeiling p) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [s4ContentionSpikeWitness]
    median3CeilingConfirmed
    naiveSingleProbeCeiling
    (fun _ a b => a == b)
    s4ContentionSpikeWitness rfl

/-- Attack 10b (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive min-of-3 ceiling detection using a single optimistic glitch
    witness (`h1=20m, h2=254m, h3=260m, eps=100m`). -/
theorem naive_min_of_three_falsely_certifies_unsaturated_ceiling_refuted :
    ¬ (∀ p : CeilingConfirmProbe,
      (median3CeilingConfirmed p == naiveMinOfThreeCeiling p) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [optimisticGlitchWitness]
    median3CeilingConfirmed
    naiveMinOfThreeCeiling
    (fun _ a b => a == b)
    optimisticGlitchWitness rfl

/-- Attack 10c (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive floor-indexed `p99` on `n = 3` samples (which silently collapsed
    `p99` to index `1 = p50` instead of worst-case tail index `2`)! -/
theorem naive_floor_p99_collapses_tail_on_three_samples_refuted :
    ¬ (∀ n : Nat, (nearestRankP99Idx n == naiveFloorP99Idx n) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [3]
    nearestRankP99Idx
    naiveFloorP99Idx
    (fun _ a b => a == b)
    3 rfl

/-- Theorem 19: Median-of-3 Near-Ceiling Confirmation & Upper-Tail Soundness:
    (a) Contention resilience: any 2-of-3 saturated probes with all 3 RD-clean
        certify `median3CeilingConfirmed = true`,
    (b) Optimistic glitch immunity: any 2-of-3 unsaturated probes (`> eps`)
        NEVER falsely certify `median3CeilingConfirmed = true`,
    (c) Fail-closed RD safety: any single RD breach (`err_i > rdBudget`) forces
        `median3CeilingConfirmed = false`,
    (d) Exact 3-sample upper-tail index: `nearestRankP99Idx 3 = 2` (never collapses to median). -/
theorem median3_ceiling_confirmation_soundness
    (p : CeilingConfirmProbe) :
    (((p.h1 ≤ p.eps ∧ p.h2 ≤ p.eps) ∨ (p.h1 ≤ p.eps ∧ p.h3 ≤ p.eps) ∨ (p.h2 ≤ p.eps ∧ p.h3 ≤ p.eps)) →
      p.err1 ≤ p.rdBudget → p.err2 ≤ p.rdBudget → p.err3 ≤ p.rdBudget →
      median3CeilingConfirmed p = true) ∧
    (((p.h1 > p.eps ∧ p.h2 > p.eps) ∨ (p.h1 > p.eps ∧ p.h3 > p.eps) ∨ (p.h2 > p.eps ∧ p.h3 > p.eps)) →
      median3CeilingConfirmed p = false) ∧
    ((p.err1 > p.rdBudget ∨ p.err2 > p.rdBudget ∨ p.err3 > p.rdBudget) →
      median3CeilingConfirmed p = false) ∧
    nearestRankP99Idx 3 = 2 := by
  refine ⟨?_, ?_, ?_, rfl⟩
  · intro hTwo hE1 hE2 hE3
    unfold median3CeilingConfirmed median3 max3
    have hMed :
        (if p.h1 ≤ p.h2 then
          if p.h2 ≤ p.h3 then p.h2 else if p.h1 ≤ p.h3 then p.h3 else p.h1
        else
          if p.h1 ≤ p.h3 then p.h1 else if p.h2 ≤ p.h3 then p.h3 else p.h2) ≤ p.eps := by
      rcases hTwo with ⟨hA, hB⟩ | ⟨hA, hB⟩ | ⟨hA, hB⟩ <;>
        split <;> split <;> first | omega | (split <;> omega)
    have hErr : max p.err1 (max p.err2 p.err3) ≤ p.rdBudget := by omega
    simp [decide_eq_true hMed, decide_eq_true hErr]
  · intro hTwoHi
    unfold median3CeilingConfirmed median3
    have hMedGt :
        (if p.h1 ≤ p.h2 then
          if p.h2 ≤ p.h3 then p.h2 else if p.h1 ≤ p.h3 then p.h3 else p.h1
        else
          if p.h1 ≤ p.h3 then p.h1 else if p.h2 ≤ p.h3 then p.h3 else p.h2) > p.eps := by
      rcases hTwoHi with ⟨hA, hB⟩ | ⟨hA, hB⟩ | ⟨hA, hB⟩ <;>
        split <;> split <;> first | omega | (split <;> omega)
    have hF : decide ((if p.h1 ≤ p.h2 then
          if p.h2 ≤ p.h3 then p.h2 else if p.h1 ≤ p.h3 then p.h3 else p.h1
        else
          if p.h1 ≤ p.h3 then p.h1 else if p.h2 ≤ p.h3 then p.h3 else p.h2) ≤ p.eps) = false :=
      decide_eq_false (by omega)
    simp [hF]
  · intro hBadE
    unfold median3CeilingConfirmed max3
    have hEF : decide (max p.err1 (max p.err2 p.err3) ≤ p.rdBudget) = false :=
      decide_eq_false (by omega)
    simp [hEF]

-- =========================================================================
-- Attacks 11a, 11b & Theorem 20:
-- Pareto-Stratified All-Sealed-Trial Silicon Law Harvesting Soundness
-- (`reasoning/evolution/features/optimizer/silicon-law-transfer.ss`,
-- enabling verified S1 -> S4 lossless Metal 3 structural law transfer!)
-- =========================================================================

structure TrialHarvestSample where
  t1Sealed            : Bool  -- Earlier lossless trial has Rank-3 SHA-256 seal
  t1ErrMilli          : Nat   -- Earlier trial measured error (e.g. 0m on FP32)
  t2Sealed            : Bool  -- Final incumbent trial has Rank-3 SHA-256 seal
  t2ErrMilli          : Nat   -- Final incumbent measured error (e.g. 50m on int8)
  targetRdBudgetMilli : Nat   -- Target RD budget (e.g. 1m on FP32 S4)
  deriving DecidableEq, Repr

/-- Naive incumbent-only harvester (Wave 4): inspects ONLY final incumbent `t2`,
    tainting lossless structural laws proven in `t1` with `t2`'s quantization error! -/
def naiveIncumbentOnlyHarvestAdmits (s : TrialHarvestSample) : Bool :=
  s.t2Sealed && decide (s.t2ErrMilli ≤ s.targetRdBudgetMilli)

/-- Naive error-stripping harvester (UNSAFE): strips quantization error off non-coding
    axes WITHOUT any Rank-3 sealed low-error trial witness! -/
def naiveErrorStrippingHarvestAdmits (s : TrialHarvestSample) : Bool :=
  s.t2Sealed

/-- Pareto-Stratified All-Sealed-Trial Harvester (Wave 5): admits a structural law
    for a target iff at least one Rank-3 SHA-256 sealed trial empirically observed
    that axis within `targetRdBudgetMilli` (ZERO error fabrication!). -/
def paretoStratifiedTrialHarvestAdmits (s : TrialHarvestSample) : Bool :=
  (s.t1Sealed && decide (s.t1ErrMilli ≤ s.targetRdBudgetMilli)) ||
  (s.t2Sealed && decide (s.t2ErrMilli ≤ s.targetRdBudgetMilli))

def s1ToS4LosslessStructuralWitness : TrialHarvestSample :=
  { t1Sealed := true, t1ErrMilli := 0,
    t2Sealed := true, t2ErrMilli := 50,
    targetRdBudgetMilli := 1 }

def unverifiedLossyTranscendentalWitness : TrialHarvestSample :=
  { t1Sealed := false, t1ErrMilli := 50,
    t2Sealed := true, t2ErrMilli := 20,
    targetRdBudgetMilli := 1 }

/-- Attack 11a (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves incumbent-only harvesting using the live S1 -> S4 lossless Metal 3
    structural law witness (`t1Err=0 <= 1`, `t2Err=50 > 1`). -/
theorem naive_incumbent_only_harvest_falsely_vetoes_s1_to_s4_refuted :
    ¬ (∀ s : TrialHarvestSample,
      (paretoStratifiedTrialHarvestAdmits s == naiveIncumbentOnlyHarvestAdmits s) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [s1ToS4LosslessStructuralWitness]
    paretoStratifiedTrialHarvestAdmits
    naiveIncumbentOnlyHarvestAdmits
    (fun _ a b => a == b)
    s1ToS4LosslessStructuralWitness rfl

/-- Attack 11b (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive error-stripping without a Rank-3 low-error trial witness. -/
theorem naive_error_stripping_admits_unverified_lossy_axis_refuted :
    ¬ (∀ s : TrialHarvestSample,
      (paretoStratifiedTrialHarvestAdmits s == naiveErrorStrippingHarvestAdmits s) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [unverifiedLossyTranscendentalWitness]
    paretoStratifiedTrialHarvestAdmits
    naiveErrorStrippingHarvestAdmits
    (fun _ a b => a == b)
    unverifiedLossyTranscendentalWitness rfl

/-- Theorem 20: Pareto-Stratified All-Sealed-Trial Harvesting Soundness:
    (a) Zero-Fabrication RD Soundness: every admitted law is backed by an actual
        Rank-3 SHA-256 sealed trial whose measured error was `≤ targetRdBudgetMilli`,
    (b) Lossless Transfer Completeness: any Rank-3 sealed lossless trial `t1` is
        preserved and admitted by strict FP32 targets even after `t2` ascends to lossy coding. -/
theorem pareto_stratified_all_sealed_trial_harvest_soundness
    (s : TrialHarvestSample) :
    (paretoStratifiedTrialHarvestAdmits s = true →
      (s.t1Sealed = true ∧ s.t1ErrMilli ≤ s.targetRdBudgetMilli) ∨
      (s.t2Sealed = true ∧ s.t2ErrMilli ≤ s.targetRdBudgetMilli)) ∧
    (s.t1Sealed = true → s.t1ErrMilli ≤ s.targetRdBudgetMilli →
      paretoStratifiedTrialHarvestAdmits s = true) := by
  refine ⟨?_, ?_⟩
  · intro hAdm
    unfold paretoStratifiedTrialHarvestAdmits at hAdm
    simp only [Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq] at hAdm
    exact hAdm
  · intro hS1 hE1
    unfold paretoStratifiedTrialHarvestAdmits
    simp [hS1, decide_eq_true hE1]

-- =========================================================================
-- Attacks 12a, 12b & Theorem 21:
-- Working-Set-Gated Monotone Hierarchical Roofline Soundness
-- (`std/contracts/roofline.ss` x `epistemic-metrics.ss`, directly fixing
-- live Wave 5 S4 `149 GB/s -> 99%` collapsing to `154.42 GB/s -> 34.32%`!)
-- =========================================================================

structure RooflineBandwidthPair where
  physBytes     : Nat
  cacheCapBytes : Nat
  bwLow         : Nat
  bwHigh        : Nat
  peakDram      : Nat
  peakL2        : Nat
  deriving DecidableEq, Repr

def naiveBandwidthCliffRooflinePct (bw peakDram peakL2 : Nat) : Nat :=
  if bw > peakDram then
    min 100 ((100 * bw) / peakL2)
  else
    min 100 ((100 * bw) / peakDram)

def naiveHybridBwCacheCliffRooflinePct
    (physBytes cacheCap bw peakDram peakL2 : Nat) : Nat :=
  if bw > peakDram && cacheCap > 0 && physBytes > 0 && physBytes ≤ cacheCap then
    min 100 ((100 * bw) / peakL2)
  else
    min 100 ((100 * bw) / peakDram)

def workingSetMonotoneRooflinePct
    (physBytes cacheCap bw peakDram peakL2 : Nat) : Nat :=
  let denom := if cacheCap > 0 && physBytes > 0 && physBytes ≤ cacheCap then peakL2 else peakDram
  min 100 ((100 * bw) / denom)

def liveS4DramCliffWitness : RooflineBandwidthPair :=
  { physBytes     := 67125248
    cacheCapBytes := 4194304
    bwLow         := 149
    bwHigh        := 154
    peakDram      := 150
    peakL2        := 450 }

def liveCacheResidentCliffWitness : RooflineBandwidthPair :=
  { physBytes     := 2097152
    cacheCapBytes := 4194304
    bwLow         := 149
    bwHigh        := 154
    peakDram      := 150
    peakL2        := 450 }

/-- Attack 12a (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves monotonicity of naive `bw > peakDram` tier switching using the live
    Wave 5 S4 counterexample (`149 GB/s -> 99%` dropping to `154 GB/s -> 34%`). -/
theorem naive_roofline_bw_cliff_violates_monotonicity_refuted :
    ¬ (∀ p : RooflineBandwidthPair,
      ((!(decide (p.bwLow ≤ p.bwHigh)) ||
        decide (workingSetMonotoneRooflinePct p.physBytes p.cacheCapBytes p.bwLow p.peakDram p.peakL2 ≤
                workingSetMonotoneRooflinePct p.physBytes p.cacheCapBytes p.bwHigh p.peakDram p.peakL2)) ==
       (!(decide (p.bwLow ≤ p.bwHigh)) ||
        decide (naiveBandwidthCliffRooflinePct p.bwLow p.peakDram p.peakL2 ≤
                naiveBandwidthCliffRooflinePct p.bwHigh p.peakDram p.peakL2))) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveS4DramCliffWitness]
    (fun p => !(decide (p.bwLow ≤ p.bwHigh)) ||
              decide (workingSetMonotoneRooflinePct p.physBytes p.cacheCapBytes p.bwLow p.peakDram p.peakL2 ≤
                      workingSetMonotoneRooflinePct p.physBytes p.cacheCapBytes p.bwHigh p.peakDram p.peakL2))
    (fun p => !(decide (p.bwLow ≤ p.bwHigh)) ||
              decide (naiveBandwidthCliffRooflinePct p.bwLow p.peakDram p.peakL2 ≤
                      naiveBandwidthCliffRooflinePct p.bwHigh p.peakDram p.peakL2))
    (fun _ a b => a == b)
    liveS4DramCliffWitness rfl

/-- Attack 12b (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves monotonicity of hybrid `bw > peakDram && physBytes <= cacheCap` switching
    on cache-resident kernels (`2 MiB <= 4 MiB`: `149 GB/s -> 99%` dropping to `34%`). -/
theorem naive_hybrid_bw_cache_cliff_violates_monotonicity_refuted :
    ¬ (∀ p : RooflineBandwidthPair,
      ((!(decide (p.bwLow ≤ p.bwHigh)) ||
        decide (workingSetMonotoneRooflinePct p.physBytes p.cacheCapBytes p.bwLow p.peakDram p.peakL2 ≤
                workingSetMonotoneRooflinePct p.physBytes p.cacheCapBytes p.bwHigh p.peakDram p.peakL2)) ==
       (!(decide (p.bwLow ≤ p.bwHigh)) ||
        decide (naiveHybridBwCacheCliffRooflinePct p.physBytes p.cacheCapBytes p.bwLow p.peakDram p.peakL2 ≤
                naiveHybridBwCacheCliffRooflinePct p.physBytes p.cacheCapBytes p.bwHigh p.peakDram p.peakL2))) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [liveCacheResidentCliffWitness]
    (fun p => !(decide (p.bwLow ≤ p.bwHigh)) ||
              decide (workingSetMonotoneRooflinePct p.physBytes p.cacheCapBytes p.bwLow p.peakDram p.peakL2 ≤
                      workingSetMonotoneRooflinePct p.physBytes p.cacheCapBytes p.bwHigh p.peakDram p.peakL2))
    (fun p => !(decide (p.bwLow ≤ p.bwHigh)) ||
              decide (naiveHybridBwCacheCliffRooflinePct p.physBytes p.cacheCapBytes p.bwLow p.peakDram p.peakL2 ≤
                      naiveHybridBwCacheCliffRooflinePct p.physBytes p.cacheCapBytes p.bwHigh p.peakDram p.peakL2))
    (fun _ a b => a == b)
    liveCacheResidentCliffWitness rfl

/-- Theorem 21: Working-Set-Gated Monotone Hierarchical Roofline Soundness:
    (a) Universal Monotonicity in achieved bandwidth `bw1 ≤ bw2` across all workloads,
    (b) Streaming DRAM saturation (`physBytes > cacheCap`, `bw ≥ peakDram > 0` => `100%`),
    (c) Cache-resident tier integrity (`0 < physBytes ≤ cacheCap` => `peakL2` denominator). -/
theorem working_set_gated_roofline_monotone_and_dram_saturation_soundness
    (physBytes cacheCap bw1 bw2 peakDram peakL2 : Nat) :
    (bw1 ≤ bw2 →
      workingSetMonotoneRooflinePct physBytes cacheCap bw1 peakDram peakL2 ≤
      workingSetMonotoneRooflinePct physBytes cacheCap bw2 peakDram peakL2) ∧
    (peakDram > 0 → physBytes > cacheCap → bw1 ≥ peakDram →
      workingSetMonotoneRooflinePct physBytes cacheCap bw1 peakDram peakL2 = 100) ∧
    (cacheCap > 0 → physBytes > 0 → physBytes ≤ cacheCap →
      workingSetMonotoneRooflinePct physBytes cacheCap bw1 peakDram peakL2 =
      min 100 ((100 * bw1) / peakL2)) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hLe
    unfold workingSetMonotoneRooflinePct
    dsimp only
    have hMul : 100 * bw1 ≤ 100 * bw2 := Nat.mul_le_mul_left 100 hLe
    have hDiv := Nat.div_le_div_right (c := if cacheCap > 0 && physBytes > 0 && physBytes ≤ cacheCap then peakL2 else peakDram) hMul
    omega
  · intro hPos hGt hGe
    unfold workingSetMonotoneRooflinePct
    have hNotLe : decide (physBytes ≤ cacheCap) = false := decide_eq_false (by omega)
    simp only [hNotLe, Bool.and_false, Bool.false_eq_true, ↓reduceIte]
    have h100 : 100 * peakDram ≤ 100 * bw1 := Nat.mul_le_mul_left 100 hGe
    have hQuot : 100 ≤ (100 * bw1) / peakDram := by
      have hDiv := Nat.div_le_div_right (c := peakDram) h100
      rw [Nat.mul_div_cancel 100 hPos] at hDiv
      exact hDiv
    exact Nat.min_eq_left hQuot
  · intro hCapPos hPhysPos hLe
    unfold workingSetMonotoneRooflinePct
    have hC : decide (cacheCap > 0) = true := decide_eq_true hCapPos
    have hP : decide (physBytes > 0) = true := decide_eq_true hPhysPos
    have hL : decide (physBytes ≤ cacheCap) = true := decide_eq_true hLe
    simp [hC, hP, hL]


end Kontinuum.Reasoning.EfficiencyCeilingHalting
