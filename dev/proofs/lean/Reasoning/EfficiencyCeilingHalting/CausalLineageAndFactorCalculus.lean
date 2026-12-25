/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Zero-Mathlib Lean 4 Submodule: Proof-Carrying Cryptographic Lineage x Evidence
  Provenance Chain, Confounder-Free Ceteris-Paribus Factor Identifiability,
  Context-Scoped Supermodular Factor-Cone, and Calibrated VOI x Pareto-Monotone
  Lyapunov Bridge (Attacks 51-53 & Theorems 60-62).
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting

-- =========================================================================
-- Attack 51 & Theorem 60:
-- Proof-Carrying Cryptographic Lineage x Evidence Provenance Chain Integrity
-- (`provenance-chain.ss`, `causal-context.ss`, `graph-loop-projection.ss`)
-- =========================================================================

structure ProvenanceChainState where
  estoreOpen                    : Bool
  sealExistsForEpoch            : Bool
  sealUntainted0Ulp             : Bool
  producerDigestBoundToEpochSpec : Bool
  lineageDagValid               : Bool
  lineageGenCount               : Nat
  incumbentNotQuarantined       : Bool
  gatesMet                      : Bool
  deriving DecidableEq, Repr

/-- Naive obligation discharge: emits `ev-goal-certified` solely from in-memory
    metric gates without verifying `evidence-store`, epoch-bound producer digest,
    or Ascent Lineage DAG health! -/
def naiveUnverifiedApexDischarge (s : ProvenanceChainState) : Bool :=
  s.gatesMet

/-- Sound proof-carrying obligation discharge: requires live `evidence-store`,
    Rank-3 untainted 0-ULP seal bound to active `(spec, crev)` producer digest,
    valid Ascent Lineage DAG, non-quarantined incumbent, AND all metric gates! -/
def soundProofCarryingApexDischarge (s : ProvenanceChainState) : Bool :=
  s.gatesMet && s.estoreOpen && s.sealExistsForEpoch && s.sealUntainted0Ulp &&
  s.producerDigestBoundToEpochSpec && s.lineageDagValid && s.incumbentNotQuarantined

structure LineagePromotionTransition where
  prevGenCount : Nat
  prevActiveGen : Nat
  deriving DecidableEq, Repr

def recordPromotionNextGen (t : LineagePromotionTransition) : Nat :=
  t.prevGenCount

def recordPromotionNextCount (t : LineagePromotionTransition) : Nat :=
  t.prevGenCount + 1

def closedEstoreApexWitness : ProvenanceChainState :=
  { estoreOpen := false, sealExistsForEpoch := false, sealUntainted0Ulp := false,
    producerDigestBoundToEpochSpec := false, lineageDagValid := true,
    lineageGenCount := 1, incumbentNotQuarantined := true, gatesMet := true }

def dummyProducerDigestWitness : ProvenanceChainState :=
  { estoreOpen := true, sealExistsForEpoch := true, sealUntainted0Ulp := true,
    producerDigestBoundToEpochSpec := false, lineageDagValid := true,
    lineageGenCount := 2, incumbentNotQuarantined := true, gatesMet := true }

/-- Attack 51 (Constructive Kernel Refutation via `decide`):
    Disproves unverified in-memory apex discharge when the evidence store is closed
    or the producer digest is unbound (hardcoded dummy `1:0:1:1`). -/
theorem attack51_unverified_apex_discharge_refuted :
    naiveUnverifiedApexDischarge closedEstoreApexWitness = true ∧
    soundProofCarryingApexDischarge closedEstoreApexWitness = false ∧
    naiveUnverifiedApexDischarge dummyProducerDigestWitness = true ∧
    soundProofCarryingApexDischarge dummyProducerDigestWitness = false := by
  decide

/-- Theorem 60 (Proof-Carrying Lineage x Evidence Provenance Chain Soundness):
    (a) `soundProofCarryingApexDischarge s = true` universally implies ALL 7
        provenance & gate invariants (open store, active-epoch seal, untainted 0-ULP,
        epoch+spec-bound producer digest, valid Ascent Lineage DAG, non-quarantined, gates met);
    (b) Recording a lineage promotion from any valid state (`prevActiveGen < prevGenCount`,
        `prevGenCount >= 1`) strictly advances `nextCount = prevGenCount + 1 > 1` AND
        maintains strict acyclicity (`prevActiveGen < nextGen`);
    (c) Closed store or unbound producer digest ALWAYS blocks apex discharge. -/
theorem proof_carrying_lineage_evidence_chain_sound :
    (∀ s : ProvenanceChainState,
      soundProofCarryingApexDischarge s = true →
      s.gatesMet = true ∧ s.estoreOpen = true ∧ s.sealExistsForEpoch = true ∧
      s.sealUntainted0Ulp = true ∧ s.producerDigestBoundToEpochSpec = true ∧
      s.lineageDagValid = true ∧ s.incumbentNotQuarantined = true) ∧
    (∀ t : LineagePromotionTransition,
      t.prevGenCount ≥ 1 → t.prevActiveGen < t.prevGenCount →
      recordPromotionNextCount t > 1 ∧ t.prevActiveGen < recordPromotionNextGen t) ∧
    (∀ s : ProvenanceChainState,
      (s.estoreOpen = false ∨ s.producerDigestBoundToEpochSpec = false ∨ s.lineageDagValid = false) →
      soundProofCarryingApexDischarge s = false) := by
  refine ⟨?_, ?_, ?_⟩
  · intro s h
    unfold soundProofCarryingApexDischarge at h
    cases hG : s.gatesMet <;> cases hO : s.estoreOpen <;> cases hE : s.sealExistsForEpoch <;>
      cases hU : s.sealUntainted0Ulp <;> cases hP : s.producerDigestBoundToEpochSpec <;>
      cases hD : s.lineageDagValid <;> cases hQ : s.incumbentNotQuarantined <;>
      simp [hG, hO, hE, hU, hP, hD, hQ] at h ⊢
  · intro t hGe hLt
    unfold recordPromotionNextCount recordPromotionNextGen
    omega
  · intro s hBad
    unfold soundProofCarryingApexDischarge
    rcases hBad with hO | hP | hD
    · simp [hO]
    · simp [hP]
    · simp [hD]

-- =========================================================================
-- Attack 52 & Theorem 61:
-- Confounder-Free Ceteris-Paribus Causal Factor Identifiability &
-- Context-Scoped Supermodular-Aware Causal Factor-Cone
-- (`operator-bench.ss`, `halt-target-envelope.ss`)
-- =========================================================================

structure FactorAttributionTrial where
  ceterisParibus      : Bool
  fourBoundAdmissible : Bool
  candLat             : Nat
  bestAdmLat          : Nat
  deriving DecidableEq, Repr

/-- Naive attribution permits non-ceteris-paribus trials from stale regimes to
    mark values taboo or erase them from `untried`, AND allows 4-bound-inadmissible
    jittery/envelope-violating trials (`candLat < bestAdmLat`) to hijack `bestValue`! -/
def naiveAttributionCanTaboo (t : FactorAttributionTrial) : Bool :=
  !t.fourBoundAdmissible || decide (t.candLat * 100 > t.bestAdmLat * 105)

def naiveTrialCanBeBest (basicClean : Bool) (_fourBoundAdm : Bool) : Bool :=
  basicClean

/-- Sound confounder-free ceteris-paribus attribution:
    - ONLY true ceteris-paribus trials (`Hamming-1` vs incumbent) may certify a value
      as `tried` (context-exhausted) or `taboo` (eliminating Simpson's paradox!),
    - ONLY 4-bound spec-admissible trials may become `bestValue` (eliminating jitter poisoning!). -/
def soundCeterisParibusCanCertifyTaboo (t : FactorAttributionTrial) : Bool :=
  t.ceterisParibus && (!t.fourBoundAdmissible || decide (t.candLat * 100 > t.bestAdmLat * 105))

def soundCeterisParibusCanMarkTried (t : FactorAttributionTrial) : Bool :=
  t.ceterisParibus

def soundTrialCanBeBest (basicClean fourBoundAdm : Bool) : Bool :=
  basicClean && fourBoundAdm

structure ContextScopedConeInput where
  incContextPairExists  : Bool
  staleCrossCtxGainBps  : Nat
  incContextGainBps     : Nat
  priorMultBps          : Nat
  supermodInteractBps   : Nat  -- >= 10000 (1.0x); > 10000 when observed multi-factor synergy exceeds marginal product
  incSpeedupBps         : Nat
  targetSpeedupBps      : Nat
  deriving DecidableEq, Repr

def clampAxisMultBps (priorBps obsGainBps : Nat) : Nat :=
  let scaled := (obsGainBps * 108) / 100
  let floored := Nat.max 11200 scaled
  Nat.min priorBps floored

/-- Naive cross-context factor-cone: shrinks an axis multiplier using a stale pair
    from an older structural regime (`unfused`), ignoring incumbent context and synergy! -/
def naiveCrossContextAxisMultBps (c : ContextScopedConeInput) : Nat :=
  if c.incContextPairExists then clampAxisMultBps c.priorMultBps c.incContextGainBps
  else clampAxisMultBps c.priorMultBps c.staleCrossCtxGainBps

/-- Sound context-scoped & supermodular-aware axis multiplier:
    - If NO incumbent-context ceteris-paribus pair exists, retains canonical probed
      fallback `13000` (`1.30x`, matching Thms 36 & 55) rather than shrinking via a
      stale cross-context pair (`10526 -> 11368`),
    - Multiplies by empirical supermodular interaction factor `max(10000, supermodInteractBps) / 10000`. -/
def soundContextScopedAxisMultBps (c : ContextScopedConeInput) : Nat :=
  let baseM := if c.incContextPairExists
               then clampAxisMultBps c.priorMultBps c.incContextGainBps
               else 13000
  let sInt  := Nat.max 10000 c.supermodInteractBps
  (baseM * sInt) / 10000

def coneSpeedupUpperBps (incSpBps axisMultBps : Nat) : Nat :=
  (incSpBps * axisMultBps * 108) / 1000000

def simpsonParadoxWitness : FactorAttributionTrial :=
  { ceterisParibus := false, fourBoundAdmissible := true, candLat := 90, bestAdmLat := 20 }

def crossContextConeWitness : ContextScopedConeInput :=
  { incContextPairExists := false, staleCrossCtxGainBps := 10526, incContextGainBps := 10000,
    priorMultBps := 20000, supermodInteractBps := 10000,
    incSpeedupBps := 20000, targetSpeedupBps := 26000 }

/-- Attack 52 (Constructive Kernel Refutation via `decide`):
    Disproves Simpson's paradox cross-regime tabooing, jittery `bestValue` poisoning,
    and stale cross-context factor-cone premature infeasibility! -/
theorem attack52_confounded_attribution_and_cross_context_cone_refuted :
    naiveAttributionCanTaboo simpsonParadoxWitness = true ∧
    soundCeterisParibusCanCertifyTaboo simpsonParadoxWitness = false ∧
    naiveTrialCanBeBest true false = true ∧
    soundTrialCanBeBest true false = false ∧
    decide (crossContextConeWitness.targetSpeedupBps >
            coneSpeedupUpperBps crossContextConeWitness.incSpeedupBps
                                (naiveCrossContextAxisMultBps crossContextConeWitness)) = true ∧
    decide (crossContextConeWitness.targetSpeedupBps >
            coneSpeedupUpperBps crossContextConeWitness.incSpeedupBps
                                (soundContextScopedAxisMultBps crossContextConeWitness)) = false := by
  decide

/-- Theorem 61 (Confounder-Free Factor Attribution & Context-Scoped Supermodular Cone Soundness):
    (a) Non-ceteris-paribus trials NEVER certify a taboo or mark a value tried in the active regime;
    (b) 4-bound-inadmissible trials NEVER hijack `bestValue`;
    (c) Without an incumbent-context ceteris-paribus pair, `soundContextScopedAxisMultBps`
        is ALWAYS `>= 13000` (zero stale cross-context shrinkage below `1.30x`!);
    (d) Positive supermodular interaction (`supermodInteractBps >= 10000`) NEVER shrinks
        the context-scoped factor-cone multiplier below its unscaled base multiplier! -/
theorem confounder_free_factor_attribution_and_context_scoped_cone_sound :
    (∀ t : FactorAttributionTrial,
      t.ceterisParibus = false →
      soundCeterisParibusCanCertifyTaboo t = false ∧
      soundCeterisParibusCanMarkTried t = false) ∧
    (∀ b : Bool, soundTrialCanBeBest b false = false) ∧
    (∀ c : ContextScopedConeInput,
      c.incContextPairExists = false →
      soundContextScopedAxisMultBps c ≥ 13000) ∧
    (∀ c : ContextScopedConeInput,
      soundContextScopedAxisMultBps c ≥
        (if c.incContextPairExists
         then clampAxisMultBps c.priorMultBps c.incContextGainBps
         else 13000)) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro t hNotCp
    unfold soundCeterisParibusCanCertifyTaboo soundCeterisParibusCanMarkTried
    simp [hNotCp]
  · intro b
    cases b <;> rfl
  · intro c hNoPair
    unfold soundContextScopedAxisMultBps
    simp only [hNoPair, Bool.false_eq_true, ↓reduceIte]
    have hGe : Nat.max 10000 c.supermodInteractBps ≥ 10000 := Nat.le_max_left _ _
    have hMul : 13000 * Nat.max 10000 c.supermodInteractBps ≥ 13000 * 10000 :=
      Nat.mul_le_mul_left 13000 hGe
    have hDiv := Nat.div_le_div_right (c := 10000) hMul
    rw [Nat.mul_div_cancel 13000 (by decide : 0 < 10000)] at hDiv
    exact hDiv
  · intro c
    unfold soundContextScopedAxisMultBps
    dsimp only
    generalize (if c.incContextPairExists = true then clampAxisMultBps c.priorMultBps c.incContextGainBps else 13000) = baseM
    have hGe : Nat.max 10000 c.supermodInteractBps ≥ 10000 := Nat.le_max_left _ _
    have hMul : baseM * Nat.max 10000 c.supermodInteractBps ≥ baseM * 10000 :=
      Nat.mul_le_mul_left baseM hGe
    have hDiv := Nat.div_le_div_right (c := 10000) hMul
    rw [Nat.mul_div_cancel baseM (by decide : 0 < 10000)] at hDiv
    exact hDiv

-- =========================================================================
-- Attack 53 & Theorem 62:
-- Calibrated Physical x Causal-Cone Upper-Bound VOI & Pareto-Monotone
-- Lyapunov Gain Bridge (`halt-target-envelope.ss`, `graph-loop-projection.ss`)
-- =========================================================================

def naiveStaticFrontierVoiBps (staticScoreBps : Nat) : Nat :=
  Nat.min 10000 staticScoreBps

def soundCalibratedFrontierVoiBps
    (allAdm nonLatSlasMet frontierEmpty : Bool)
    (physHeadroomBps coneHeadroomBps : Nat) : Nat :=
  if !allAdm || !nonLatSlasMet then 10000
  else if frontierEmpty then 0
  else Nat.min 10000 (Nat.min physHeadroomBps coneHeadroomBps)

def paretoGainBps (pLat pStruct nLat nStruct : Nat) : Nat :=
  if nLat ≤ pLat then
    let gLat := if pLat > 0 && nLat < pLat then ((pLat - nLat) * 10000) / pLat else 0
    let gStr := if pStruct > 0 && nStruct < pStruct then ((pStruct - nStruct) * 10000) / pStruct else 0
    Nat.max gLat gStr
  else 0

/-- Attack 53 (Constructive Kernel Refutation via `decide`):
    Disproves uncalibrated static VOI at the physical wall (`physHeadroom = 50 bps`,
    `voiThreshold = 200 bps`, `staticScore = 9000 bps`) AND verifies Pareto-monotone
    gain on `(500, 64) -> (499, 32)` (`5000 bps >= 50 bps`). -/
theorem attack53_uncalibrated_voi_and_pareto_lyapunov_bridge_refuted :
    decide (naiveStaticFrontierVoiBps 9000 ≤ 200) = false ∧
    decide (soundCalibratedFrontierVoiBps true true false 50 4000 ≤ 200) = true ∧
    paretoGainBps 500 64 499 32 = 5000 ∧
    paretoGainBps 500 64 500 32 = 5000 := by
  decide

/-- Theorem 62 (Calibrated Physical x Causal-Cone VOI & Pareto-Lyapunov Soundness):
    (a) Inadmissible incumbents or open non-latency SLAs NEVER get VOI-pruned
        (whenever `voiThreshBps < 10000`, `soundCalibratedFrontierVoiBps > voiThreshBps`);
    (b) On an admissible incumbent with all non-latency SLAs met, whenever EITHER
        physical headroom `<= voiThreshBps` OR causal-cone headroom `<= voiThreshBps`,
        calibrated VOI strictly triggers `<= voiThreshBps` (zero wasted oracle calls at wall!);
    (c) For ANY non-regressing Pareto improvement (`nLat <= pLat ∧ nStruct < pStruct`),
        `paretoGainBps` is ALWAYS at least the structural reduction ratio
        `((pStruct - nStruct) * 10000) / pStruct` regardless of how small `pLat - nLat` is! -/
theorem calibrated_voi_and_pareto_monotone_lyapunov_bridge_sound :
    (∀ allAdm nonLatMet fEmpty physBps coneBps threshBps : Nat,
      allAdm = 0 ∨ nonLatMet = 0 → threshBps < 10000 →
      soundCalibratedFrontierVoiBps (decide (allAdm > 0)) (decide (nonLatMet > 0))
        (decide (fEmpty > 0)) physBps coneBps > threshBps) ∧
    (∀ physBps coneBps threshBps : Nat,
      (physBps ≤ threshBps ∨ coneBps ≤ threshBps) →
      soundCalibratedFrontierVoiBps true true false physBps coneBps ≤ threshBps) ∧
    (∀ pLat pStruct nLat nStruct : Nat,
      nLat ≤ pLat → pStruct > 0 → nStruct < pStruct →
      paretoGainBps pLat pStruct nLat nStruct ≥ ((pStruct - nStruct) * 10000) / pStruct) := by
  refine ⟨?_, ?_, ?_⟩
  · intro allAdm nonLatMet fEmpty physBps coneBps threshBps hOpen hLt
    unfold soundCalibratedFrontierVoiBps
    rcases hOpen with hA | hN
    · subst hA; simp [hLt]
    · subst hN; simp [hLt]
  · intro physBps coneBps threshBps hBound
    unfold soundCalibratedFrontierVoiBps
    simp only [Bool.not_true, Bool.or_self, Bool.false_eq_true, ↓reduceIte]
    rcases hBound with hP | hC
    · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.le_trans (Nat.min_le_left _ _) hP)
    · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.le_trans (Nat.min_le_right _ _) hC)
  · intro pLat pStruct nLat nStruct hLat hPos hStr
    unfold paretoGainBps
    simp only [hLat, ↓reduceIte, decide_eq_true hPos, decide_eq_true hStr, Bool.and_self]
    exact Nat.le_max_right _ _

end Kontinuum.Reasoning.EfficiencyCeilingHalting
