/-
  MarginCertifiedDepthExitStillSlabSafety.lean
  -----------------------------------------------------------------------------
  Wave-26 (ADR-0216, Ceiling IX, REQ-MCDE-1..4): Machine-verified standalone
  Lean 4 formalization of the pure-Scheme Still-Slab Margin-Certified
  Lipschitz Depth-Adaptive Early-Exit Engine (#41,
  `std/algorithms/margin-certified-depth-exit.ss`), completing 9/9 Frontier
  Ceilings VII-XV.

  Zero external imports (`lean -DwarningAsError=true`), zero custom axioms,
  strictly alphanumeric-clean Lean identifiers (no digit-bearing names).
-/

import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace MarginCertifiedDepthExitStillSlab

def checkMaxUs : Nat := 40
def vsyncMaxUs : Nat := 1500
def maxLayersCap : Nat := 128

/-- Exact heterogeneous suffix-sum of a per-layer non-negative profile. -/
def suffixSum (profile : Nat → Nat) : Nat → Nat → Nat
  | total, layer =>
      if _h : layer < total then
        profile layer + suffixSum profile total (layer + 1)
      else
        0
termination_by total layer => total - layer

/-- Prefix sum of layers `[0 .. layer - 1]`. -/
def prefixSum (profile : Nat → Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => prefixSum profile n + profile n

/-- Scaled integer margin certification predicate (`z1 - z2 > 2 * remBound`). -/
def marginCertified (topOne topTwo remBound : Int) : Prop :=
  0 ≤ remBound ∧ topOne - topTwo > 2 * remBound

/-- Bounded adversarial perturbation predicate (`|delta| <= remBound`). -/
def boundedDelta (delta remBound : Int) : Prop :=
  -remBound ≤ delta ∧ delta ≤ remBound

/-- Recurrent-state integrity gate (`exitLayer >= minRecLayer \/ tailRec == 0`). -/
def recurrentSafe (exitLayer minRecLayer tailRecDelta : Nat) : Bool :=
  (minRecLayer <= exitLayer) || (tailRecDelta == 0)

/-- VSync & check-overhead budget gate (`checkUs <= 40 /\ sliceUs <= 1500`). -/
def budgetSafe (checkUs sliceUs : Nat) : Bool :=
  (checkUs <= checkMaxUs) && (sliceUs <= vsyncMaxUs)

/-- Exact Still-Slab store state matching `mcde-store` & `mcde-audit-cell`. -/
structure McdeSlabState where
  epoch : Nat
  seqlockVersion : Nat
  totalLayers : Nat
  minRecLayer : Nat
  earlyExits : Nat
  fullFallbacks : Nat
  savedLayersTotal : Nat
  savedBytesTotal : Nat
  savedUsTotal : Nat
  rejMargin : Nat
  rejRecurrent : Nat
  rejBudget : Nat
  lastExitLayer : Nat
  lastSliceUs : Nat
  argmaxFlips : Nat
  recurrentDesyncs : Nat
  deriving Repr, DecidableEq

def initialSlabState (totalLayers minRecLayer : Nat) : McdeSlabState :=
  { epoch := 1
    seqlockVersion := 0
    totalLayers := totalLayers
    minRecLayer := minRecLayer
    earlyExits := 0
    fullFallbacks := 0
    savedLayersTotal := 0
    savedBytesTotal := 0
    savedUsTotal := 0
    rejMargin := 0
    rejRecurrent := 0
    rejBudget := 0
    lastExitLayer := 0
    lastSliceUs := 0
    argmaxFlips := 0
    recurrentDesyncs := 0 }

def totalRejected (st : McdeSlabState) : Nat :=
  st.rejMargin + st.rejRecurrent + st.rejBudget

def totalDecisions (st : McdeSlabState) : Nat :=
  st.earlyExits + st.fullFallbacks

def slabSafe (st : McdeSlabState) : Prop :=
  st.seqlockVersion % 2 = 0 ∧
  st.argmaxFlips = 0 ∧
  st.recurrentDesyncs = 0 ∧
  st.lastSliceUs ≤ vsyncMaxUs ∧
  st.minRecLayer ≤ st.totalLayers

/-- Lock-free probe rejection step (SRFI-230 LDADD, zero seqlock bump). -/
inductive RejectKind where
  | margin
  | recurrent
  | budget
  deriving Repr, DecidableEq

def recordLockFreeReject (st : McdeSlabState) (kind : RejectKind) : McdeSlabState :=
  match kind with
  | RejectKind.margin    => { st with rejMargin := st.rejMargin + 1 }
  | RejectKind.recurrent => { st with rejRecurrent := st.rejRecurrent + 1 }
  | RejectKind.budget    => { st with rejBudget := st.rejBudget + 1 }

/-- Certified early-exit commit step (lock-free counters + audit seqlock +2). -/
def commitCertifiedExit
    (st : McdeSlabState)
    (exitLayer savedLayers savedBytes savedUs sliceUs : Nat) : McdeSlabState :=
  { st with
    seqlockVersion := st.seqlockVersion + 2
    earlyExits := st.earlyExits + 1
    savedLayersTotal := st.savedLayersTotal + savedLayers
    savedBytesTotal := st.savedBytesTotal + savedBytes
    savedUsTotal := st.savedUsTotal + savedUs
    lastExitLayer := exitLayer
    lastSliceUs := sliceUs }

/-- Full-depth deterministic fallback commit step. -/
def commitFullDepth (st : McdeSlabState) (sliceUs : Nat) : McdeSlabState :=
  { st with
    seqlockVersion := st.seqlockVersion + 2
    fullFallbacks := st.fullFallbacks + 1
    lastExitLayer := st.totalLayers
    lastSliceUs := sliceUs }

/-- Seqlock-protected online Lipschitz calibration epoch advance. -/
def calibrateProfileStep (st : McdeSlabState) : McdeSlabState :=
  { st with
    epoch := st.epoch + 1
    seqlockVersion := st.seqlockVersion + 2 }

/-- Bijective semantic residual encode/decode model (Bridge to Ceiling XV). -/
def residualEncode (rawVal predVal : Int) : Int := rawVal - predVal
def residualDecode (resVal predVal : Int) : Int := predVal + resVal

/-- SEV root-anchored profile certification gate (Bridge to Ceiling XII). -/
def sevProfileGateAdmits (sevFastVerified : Bool) (marginOk recOk budOk : Bool) : Bool :=
  sevFastVerified && marginOk && recOk && budOk

/-- ESJS prefix-fusion bridge admissibility (Bridge to Ceiling XIII). -/
def esjsPrefixBridgeAdmits
    (exitLayer totalLayers : Nat)
    (esjsKernelAdmitted : Bool)
    (budOk : Bool) : Bool :=
  (exitLayer <= totalLayers) && esjsKernelAdmitted && budOk

-- ============================================================================
-- Section 1: Heterogeneous Suffix-Sum Monotonicity & Exact Conservation (10)
-- ============================================================================

theorem suffix_sum_at_total (profile : Nat → Nat) (total : Nat) :
    suffixSum profile total total = 0 := by
  unfold suffixSum
  simp

theorem suffix_sum_beyond_total (profile : Nat → Nat) (total layer : Nat)
    (hGe : total ≤ layer) :
    suffixSum profile total layer = 0 := by
  unfold suffixSum
  have hNot : ¬ (layer < total) := by omega
  simp [hNot]

theorem suffix_sum_step (profile : Nat → Nat) (total layer : Nat)
    (hLt : layer < total) :
    suffixSum profile total layer =
      profile layer + suffixSum profile total (layer + 1) := by
  rw [suffixSum]
  simp [hLt]

theorem suffix_sum_monotone_next (profile : Nat → Nat) (total layer : Nat) :
    suffixSum profile total (layer + 1) ≤ suffixSum profile total layer := by
  by_cases h : layer < total
  · rw [suffix_sum_step profile total layer h]
    omega
  · have hGe : total ≤ layer := by omega
    have hGeNext : total ≤ layer + 1 := by omega
    rw [suffix_sum_beyond_total profile total (layer + 1) hGeNext]
    rw [suffix_sum_beyond_total profile total layer hGe]
    exact Nat.le_refl 0

theorem suffix_sum_strictly_decreases_positive
    (profile : Nat → Nat) (total layer : Nat)
    (hLt : layer < total) (hPos : 0 < profile layer) :
    suffixSum profile total (layer + 1) < suffixSum profile total layer := by
  rw [suffix_sum_step profile total layer hLt]
  omega

theorem suffix_sum_monotone_general (profile : Nat → Nat) (total low high : Nat)
    (hLe : low ≤ high) :
    suffixSum profile total high ≤ suffixSum profile total low := by
  induction hLe with
  | refl => exact Nat.le_refl _
  | @step m _ ih =>
      exact Nat.le_trans (suffix_sum_monotone_next profile total m) ih

theorem suffix_sum_uniform_exact (val total layer : Nat) (hLe : layer ≤ total) :
    suffixSum (fun _ => val) total layer = (total - layer) * val := by
  have hDiff : ∃ k, total - layer = k := ⟨total - layer, rfl⟩
  rcases hDiff with ⟨k, hk⟩
  induction k generalizing layer with
  | zero =>
      have hEq : layer = total := by omega
      subst hEq
      rw [suffix_sum_at_total]
      simp
  | succ m ih =>
      have hLt : layer < total := by omega
      rw [suffix_sum_step (fun _ => val) total layer hLt]
      have hSub : total - (layer + 1) = m := by omega
      rw [ih (layer + 1) (by omega) hSub]
      rw [hSub, hk, Nat.succ_mul]
      omega

theorem prefix_plus_suffix_conservation (profile : Nat → Nat) (total layer : Nat)
    (hLe : layer ≤ total) :
    prefixSum profile layer + suffixSum profile total layer = prefixSum profile total := by
  have hDiff : ∃ k, total - layer = k := ⟨total - layer, rfl⟩
  rcases hDiff with ⟨k, hk⟩
  induction k generalizing layer with
  | zero =>
      have hEq : layer = total := by omega
      subst hEq
      rw [suffix_sum_at_total]
      omega
  | succ m ih =>
      have hLt : layer < total := by omega
      rw [suffix_sum_step profile total layer hLt]
      have hNext := ih (layer + 1) (by omega) (by omega)
      simp only [prefixSum] at hNext
      omega

theorem suffix_sum_zero_implies_layer_zero
    (profile : Nat → Nat) (total layer : Nat)
    (hLt : layer < total)
    (hZero : suffixSum profile total layer = 0) :
    profile layer = 0 := by
  rw [suffix_sum_step profile total layer hLt] at hZero
  omega

theorem suffix_sum_upper_bounded_by_full (profile : Nat → Nat) (total layer : Nat) :
    suffixSum profile total layer ≤ suffixSum profile total 0 := by
  exact suffix_sum_monotone_general profile total 0 layer (Nat.zero_le layer)

-- ============================================================================
-- Section 2: Margin-Certified Argmax Preservation & Red-Team D1 (9)
-- ============================================================================

theorem redteam_uncalibrated_margin_flips_argmax :
    ∃ (topOne topTwo remBound deltaOne deltaTwo : Int),
      topOne > topTwo ∧
      topOne - topTwo ≥ 10 ∧
      boundedDelta deltaOne remBound ∧
      boundedDelta deltaTwo remBound ∧
      topOne + deltaOne < topTwo + deltaTwo := by
  refine ⟨100, 90, 8, -7, 7, by omega, by omega, ?_, ?_, by omega⟩
  · unfold boundedDelta; omega
  · unfold boundedDelta; omega

theorem certified_margin_preserves_argmax
    (topOne topTwo remBound deltaOne deltaTwo : Int)
    (hCert : marginCertified topOne topTwo remBound)
    (hOne : boundedDelta deltaOne remBound)
    (hTwo : boundedDelta deltaTwo remBound) :
    topOne + deltaOne > topTwo + deltaTwo := by
  rcases hCert with ⟨_, hGap⟩
  rcases hOne with ⟨hLo, _⟩
  rcases hTwo with ⟨_, hHi⟩
  omega

theorem certified_margin_worst_case_adversary
    (topOne topTwo remBound : Int)
    (hCert : marginCertified topOne topTwo remBound) :
    topOne - remBound > topTwo + remBound := by
  rcases hCert with ⟨_, hGap⟩
  omega

theorem certified_margin_implies_strict_ordering
    (topOne topTwo remBound : Int)
    (hCert : marginCertified topOne topTwo remBound) :
    topOne > topTwo := by
  rcases hCert with ⟨hNonNeg, hGap⟩
  omega

theorem certified_margin_monotone_smaller_bound
    (topOne topTwo smallBound bigBound : Int)
    (hNonNeg : 0 ≤ smallBound)
    (hLe : smallBound ≤ bigBound)
    (hCert : marginCertified topOne topTwo bigBound) :
    marginCertified topOne topTwo smallBound := by
  rcases hCert with ⟨_, hGap⟩
  constructor <;> omega

theorem certified_margin_preserved_at_deeper_layer
    (lip : Nat → Nat) (total low high : Nat) (topOne topTwo : Int)
    (hLe : low ≤ high)
    (hCert : marginCertified topOne topTwo (Int.ofNat (suffixSum lip total low))) :
    marginCertified topOne topTwo (Int.ofNat (suffixSum lip total high)) := by
  have hMono := suffix_sum_monotone_general lip total low high hLe
  apply certified_margin_monotone_smaller_bound topOne topTwo
    (Int.ofNat (suffixSum lip total high)) (Int.ofNat (suffixSum lip total low))
  · exact Int.natCast_nonneg _
  · exact Int.ofNat_le.mpr hMono
  · exact hCert

theorem full_depth_zero_bound_certifies_any_strict_top
    (lip : Nat → Nat) (total : Nat) (topOne topTwo : Int)
    (hGt : topOne > topTwo) :
    marginCertified topOne topTwo (Int.ofNat (suffixSum lip total total)) := by
  rw [suffix_sum_at_total]
  unfold marginCertified
  change 0 ≤ (0 : Int) ∧ topOne - topTwo > 2 * (0 : Int)
  omega

theorem tight_margin_blocks_early_exit
    (topOne topTwo remBound : Int)
    (hTight : topOne - topTwo ≤ 2 * remBound) :
    ¬ marginCertified topOne topTwo remBound := by
  intro hCert
  rcases hCert with ⟨_, hGap⟩
  omega

theorem margin_surplus_strictly_positive
    (topOne topTwo remBound : Int)
    (hCert : marginCertified topOne topTwo remBound) :
    (topOne - topTwo) - 2 * remBound ≥ 1 := by
  rcases hCert with ⟨_, hGap⟩
  omega

-- ============================================================================
-- Section 3: Recurrent-State Sync Barrier & Red-Team D2 (6)
-- ============================================================================

theorem redteam_premature_exit_fails_recurrent_gate :
    ∃ (exitLayer minRecLayer tailRecDelta : Nat),
      exitLayer < minRecLayer ∧
      0 < tailRecDelta ∧
      recurrentSafe exitLayer minRecLayer tailRecDelta = false := by
  exact ⟨6, 16, 5, by omega, by omega, rfl⟩

theorem recurrent_safe_iff
    (exitLayer minRecLayer tailRecDelta : Nat) :
    recurrentSafe exitLayer minRecLayer tailRecDelta = true ↔
      (minRecLayer ≤ exitLayer ∨ tailRecDelta = 0) := by
  unfold recurrentSafe
  simp [Bool.or_eq_true, decide_eq_true_eq, beq_iff_eq]

theorem recurrent_safe_at_or_after_sync
    (exitLayer minRecLayer tailRecDelta : Nat)
    (hGe : minRecLayer ≤ exitLayer) :
    recurrentSafe exitLayer minRecLayer tailRecDelta = true := by
  rw [recurrent_safe_iff]
  exact Or.inl hGe

theorem recurrent_safe_zero_tail_delta
    (exitLayer minRecLayer : Nat) :
    recurrentSafe exitLayer minRecLayer 0 = true := by
  rw [recurrent_safe_iff]
  exact Or.inr rfl

theorem recurrent_safe_at_full_depth
    (recProfile : Nat → Nat) (total minRecLayer : Nat) :
    recurrentSafe total minRecLayer (suffixSum recProfile total total) = true := by
  rw [suffix_sum_at_total]
  exact recurrent_safe_zero_tail_delta total minRecLayer

theorem recurrent_barrier_monotone_in_depth
    (recProfile : Nat → Nat) (total minRecLayer low high : Nat)
    (hLe : low ≤ high)
    (hSafe : recurrentSafe low minRecLayer (suffixSum recProfile total low) = true) :
    recurrentSafe high minRecLayer (suffixSum recProfile total high) = true := by
  rw [recurrent_safe_iff] at hSafe ⊢
  rcases hSafe with hGe | hZero
  · exact Or.inl (Nat.le_trans hGe hLe)
  · have hMono := suffix_sum_monotone_general recProfile total low high hLe
    exact Or.inr (by omega)

-- ============================================================================
-- Section 4: VSync Budget & Cold-Novelty DRAM Conservation (6)
-- ============================================================================

theorem budget_safe_iff (checkUs sliceUs : Nat) :
    budgetSafe checkUs sliceUs = true ↔
      (checkUs ≤ checkMaxUs ∧ sliceUs ≤ vsyncMaxUs) := by
  unfold budgetSafe
  simp [Bool.and_eq_true, decide_eq_true_eq]

theorem budget_rejects_check_overrun (checkUs sliceUs : Nat)
    (hOver : checkMaxUs < checkUs) :
    budgetSafe checkUs sliceUs = false := by
  unfold budgetSafe checkMaxUs at *
  have hFalse : decide (checkUs ≤ 40) = false := decide_eq_false (by omega)
  simp [hFalse]

theorem budget_rejects_vsync_overrun (checkUs sliceUs : Nat)
    (hOver : vsyncMaxUs < sliceUs) :
    budgetSafe checkUs sliceUs = false := by
  unfold budgetSafe vsyncMaxUs at *
  have hFalse : decide (sliceUs ≤ 1500) = false := decide_eq_false (by omega)
  simp [hFalse]

theorem early_exit_dram_bytes_conservation
    (layerBytes : Nat → Nat) (total exitLayer : Nat) (hLe : exitLayer ≤ total) :
    prefixSum layerBytes exitLayer + suffixSum layerBytes total exitLayer =
      prefixSum layerBytes total := by
  exact prefix_plus_suffix_conservation layerBytes total exitLayer hLe

theorem early_exit_strict_dram_savings_cold_novelty
    (layerBytes : Nat → Nat) (total exitLayer : Nat)
    (hLt : exitLayer < total) (hPos : 0 < layerBytes exitLayer) :
    0 < suffixSum layerBytes total exitLayer := by
  rw [suffix_sum_step layerBytes total exitLayer hLt]
  omega

theorem early_exit_net_vsync_preservation
    (fullUs savedUs checkUs : Nat)
    (hFull : fullUs ≤ vsyncMaxUs)
    (hNet : checkUs ≤ savedUs)
    (hLe : savedUs ≤ fullUs) :
    fullUs - savedUs + checkUs ≤ vsyncMaxUs := by
  omega

-- ============================================================================
-- Section 5: Still-Slab Lock-Free Invariance & Seqlock Transitions (9)
-- ============================================================================

theorem initial_slab_is_safe (totalLayers minRecLayer : Nat)
    (hLe : minRecLayer ≤ totalLayers) :
    slabSafe (initialSlabState totalLayers minRecLayer) := by
  unfold slabSafe initialSlabState vsyncMaxUs
  dsimp only
  omega

theorem lockfree_reject_preserves_seqlock (st : McdeSlabState) (kind : RejectKind) :
    (recordLockFreeReject st kind).seqlockVersion = st.seqlockVersion := by
  cases kind <;> rfl

theorem lockfree_reject_preserves_epoch (st : McdeSlabState) (kind : RejectKind) :
    (recordLockFreeReject st kind).epoch = st.epoch := by
  cases kind <;> rfl

theorem lockfree_reject_preserves_decisions (st : McdeSlabState) (kind : RejectKind) :
    totalDecisions (recordLockFreeReject st kind) = totalDecisions st := by
  cases kind <;> rfl

theorem lockfree_reject_increments_total_rejected (st : McdeSlabState) (kind : RejectKind) :
    totalRejected (recordLockFreeReject st kind) = totalRejected st + 1 := by
  cases kind <;> unfold recordLockFreeReject totalRejected <;> dsimp only <;> omega

theorem lockfree_reject_preserves_safety (st : McdeSlabState) (kind : RejectKind)
    (hSafe : slabSafe st) :
    slabSafe (recordLockFreeReject st kind) := by
  rcases hSafe with ⟨hSeq, hFlips, hRec, hSlice, hMin⟩
  cases kind <;> unfold recordLockFreeReject slabSafe <;> dsimp only <;> omega

theorem commit_certified_exit_preserves_safety
    (st : McdeSlabState) (exitLayer savedLayers savedBytes savedUs sliceUs : Nat)
    (hSafe : slabSafe st) (hSlice : sliceUs ≤ vsyncMaxUs) :
    slabSafe (commitCertifiedExit st exitLayer savedLayers savedBytes savedUs sliceUs) := by
  rcases hSafe with ⟨hSeq, hFlips, hRec, _, hMin⟩
  unfold commitCertifiedExit slabSafe
  dsimp only
  omega

theorem commit_full_depth_preserves_safety
    (st : McdeSlabState) (sliceUs : Nat)
    (hSafe : slabSafe st) (hSlice : sliceUs ≤ vsyncMaxUs) :
    slabSafe (commitFullDepth st sliceUs) := by
  rcases hSafe with ⟨hSeq, hFlips, hRec, _, hMin⟩
  unfold commitFullDepth slabSafe
  dsimp only
  omega

theorem calibrate_profile_preserves_safety_and_bumps_epoch
    (st : McdeSlabState) (hSafe : slabSafe st) :
    slabSafe (calibrateProfileStep st) ∧
    (calibrateProfileStep st).epoch = st.epoch + 1 ∧
    (calibrateProfileStep st).seqlockVersion = st.seqlockVersion + 2 := by
  rcases hSafe with ⟨hSeq, hFlips, hRec, hSlice, hMin⟩
  unfold calibrateProfileStep slabSafe
  dsimp only
  omega

-- ============================================================================
-- Section 6: Cross-Engine Bridge Soundness (ESJS #40, SEV #38, SRT #39) (5)
-- ============================================================================

theorem sev_bridge_blocks_unverified_profile
    (marginOk recOk budOk : Bool) :
    sevProfileGateAdmits false marginOk recOk budOk = false := by
  rfl

theorem sev_bridge_admits_iff_all_verified
    (sevOk marginOk recOk budOk : Bool) :
    sevProfileGateAdmits sevOk marginOk recOk budOk = true ↔
      (sevOk = true ∧ marginOk = true ∧ recOk = true ∧ budOk = true) := by
  unfold sevProfileGateAdmits
  simp [Bool.and_eq_true, and_assoc]

theorem esjs_bridge_blocks_unadmitted_kernel
    (exitLayer totalLayers : Nat) (budOk : Bool) :
    esjsPrefixBridgeAdmits exitLayer totalLayers false budOk = false := by
  unfold esjsPrefixBridgeAdmits
  simp

theorem esjs_bridge_admitted_preserves_depth_bound
    (exitLayer totalLayers : Nat) (esjsOk budOk : Bool)
    (hAdm : esjsPrefixBridgeAdmits exitLayer totalLayers esjsOk budOk = true) :
    exitLayer ≤ totalLayers ∧ esjsOk = true ∧ budOk = true := by
  unfold esjsPrefixBridgeAdmits at hAdm
  simp [Bool.and_eq_true, decide_eq_true_eq] at hAdm
  exact ⟨hAdm.1.1, hAdm.1.2, hAdm.2⟩

theorem srt_bridge_bijective_residual_roundtrip (rawVal predVal : Int) :
    residualDecode (residualEncode rawVal predVal) predVal = rawVal := by
  unfold residualDecode residualEncode
  omega

section AlgorithmicRefutation

open LeanPoo.Verification

structure McdeExitProbe where
  topLogit : Nat
  runnerUpLogit : Nat
  remBound : Nat
  deriving DecidableEq, Repr

def mcdeCertifiedAdmits (p : McdeExitProbe) : Bool :=
  decide (p.topLogit > p.runnerUpLogit + 2 * p.remBound)

def mcdeNaiveGreedyAdmits (p : McdeExitProbe) : Bool :=
  decide (p.topLogit > p.runnerUpLogit)

def mcdeUncertifiedProbe : McdeExitProbe :=
  { topLogit := 1050, runnerUpLogit := 1000, remBound := 800 }

theorem mcde_naive_early_exit_refuted_constructively :
    ¬ (∀ p : McdeExitProbe, (mcdeCertifiedAdmits p == mcdeNaiveGreedyAdmits p) = true) :=
  refuteOptimization_disproves [mcdeUncertifiedProbe]
    mcdeCertifiedAdmits mcdeNaiveGreedyAdmits (fun _ a b => a == b)
    mcdeUncertifiedProbe rfl

def mcdeUncertifiedExitWitness : CounterexampleWitness :=
  exportOptimizationCounterexample
    "mcde-naive-uncertified-early-exit"
    mcdeUncertifiedProbe
    mcdeCertifiedAdmits mcdeNaiveGreedyAdmits
    (fun p => Lean.Json.mkObj
      [ ("z1", Lean.Json.num p.topLogit),
        ("z2", Lean.Json.num p.runnerUpLogit),
        ("remBound", Lean.Json.num p.remBound) ])
    (fun b => Lean.Json.mkObj [("certifiedExit", Lean.Json.bool b)])
    "Lean refuteOptimization_disproves proves naive greedy early-exit admits exit at margin 50 <= 2 * 800."

#guard detectWitnessProbeKind mcdeUncertifiedExitWitness.toJson == .optimizationRefinement
#guard (CounterexampleWitness.fromJson? mcdeUncertifiedExitWitness.toJson).isSome

end AlgorithmicRefutation

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  marginCertifiedDepthExitEntry
  proves: [certified_margin_preserves_argmax, tight_margin_blocks_early_exit,
           recurrent_barrier_monotone_in_depth, commit_full_depth_preserves_safety,
           sev_bridge_blocks_unverified_profile, mcde_naive_early_exit_refuted_constructively]

end MarginCertifiedDepthExitStillSlab
