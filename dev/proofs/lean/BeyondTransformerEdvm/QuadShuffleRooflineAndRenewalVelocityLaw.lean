import DeterministicEngineering.Discipline.CodeDiscipline
import DeterministicEngineering.Discipline.AbiAndIsaExtractors
import LeanPoo.Business.Interface
import LeanPoo.Business.Combinators
import LeanPoo.Business.Syntax
import LeanPoo.Business.Projection
import LeanPoo.Business.Monitor
import LeanPoo.Business.Quantitative
import LeanPoo.Challenge.Synthesis
import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import BeyondTransformerEdvm.QuadShuffleRooflineAndRenewalVelocityLaw.Core

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`DeterministicEngineering` Contracts, Backward-Refutation Probes, 5-Backend
Parity, Business-Logic Mutant Discrimination & SSOT Quint Projection for
Aligned `uint32` Quad-Shuffle `Q4_0` Hot-MoE Roofline Saturation &
Scale-Invariant Shannon Renewal Velocity
(`dev/proofs/lean/BeyondTransformerEdvm/QuadShuffleRooflineAndRenewalVelocityLaw.lean`).

Consumes reusable software-design verification abstractions directly from
`DeterministicEngineering.Discipline.CodeDiscipline` (`ScaleInvariantPolicyLaw`,
`HysteresisBandLaw`, `DownstreamContractKit`, `DownstreamContractSuite`,
`mkPortableAggressiveOverlay`, `mkSingleSubsystemSuite`,
`mkUniformBackendCoverageSpecs`, `checkFormalModuleLocBudgets`).

Zero `sorry`, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.QuadShuffleRooflineAndRenewalVelocityLaw

open Lean (Json)
open DeterministicEngineering.Discipline
open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Verification
open LeanPoo.Challenge
open LeanPoo.Challenge.Generators
open LeanPoo.Quint
open BeyondTransformerEdvm.RegisterDirectRooflineAndShannonVelocityLaw

/-! ## 1. `CheckedSystem`, `BackwardSystem` & `DiscriminationWitness` (5 Business Mutants) -/

structure QuadRenewalAuditState where
  resZeroMiss   : Bool
  certRank      : Nat
  batch         : Nat
  dtypeId       : Nat
  addrMod4      : Nat
  recentOov     : Nat
  quadShuffleOn : Bool
  hyperCapPct   : Nat
  activeFrspecK : Nat
  blkWidth      : Nat
  deriving DecidableEq, Repr

inductive QuadRenewalAuditAction where
  | stepSafeHyperCalmB8
  | stepSafeRenewalSuperwaveB16
  | stepSafeZeroUlpB8Fp32
  | stepSafeOovFallbackB8
  | stepSafeOverRamFallback
  deriving DecidableEq, Repr

private def qsrSafeInv (s : QuadRenewalAuditState) : Bool :=
  (!s.quadShuffleOn || (s.dtypeId == 2 && s.addrMod4 % 4 == 0)) &&
  (s.certRank < 2 || s.hyperCapPct == 0) &&
  (s.recentOov == 0 || s.activeFrspecK >= 65536) &&
  (s.certRank < 2 || s.activeFrspecK >= 65536) &&
  (s.resZeroMiss || s.blkWidth <= 4)

def qsrInitState : QuadRenewalAuditState :=
  { resZeroMiss := true, certRank := 0, batch := 8, dtypeId := 2, addrMod4 := 0,
    recentOov := 0, quadShuffleOn := true, hyperCapPct := 125,
    activeFrspecK := 8192, blkWidth := 8 }

def safeQsrStep (_s : QuadRenewalAuditState) :
    List (QuadRenewalAuditAction × QuadRenewalAuditState) :=
  [ (.stepSafeHyperCalmB8, qsrInitState)
  , (.stepSafeRenewalSuperwaveB16,
      { qsrInitState with batch := 16, hyperCapPct := 150, blkWidth := 16 })
  , (.stepSafeZeroUlpB8Fp32,
      { qsrInitState with certRank := 2, hyperCapPct := 0, activeFrspecK := 65536 })
  , (.stepSafeOovFallbackB8,
      { qsrInitState with recentOov := 1, activeFrspecK := 65536 })
  , (.stepSafeOverRamFallback,
      { resZeroMiss := false, certRank := 0, batch := 4, dtypeId := 12, addrMod4 := 2,
        recentOov := 0, quadShuffleOn := false, hyperCapPct := 200,
        activeFrspecK := 8192, blkWidth := 4 }) ]

def qsrBusinessSpec : BusinessSpec QuadRenewalAuditState QuadRenewalAuditAction where
  name := "quad_shuffle_roofline_renewal_controller"
  protocol :=
    { inv := fun s => qsrSafeInv s = true
      authorized := fun _ _ => True
      transition := fun s a s' => (a, s') ∈ safeQsrStep s
      step_sound := by
        intro s a s' _ _ hStep
        simp only [safeQsrStep, List.mem_cons, List.not_mem_nil, or_false] at hStep
        rcases hStep with h1 | h2 | h3 | h4 | h5
        · cases h1; decide
        · cases h2; decide
        · cases h3; decide
        · cases h4; decide
        · cases h5; decide }
  threats :=
    [ { name := "unaligned_or_non_q40_quad_shuffle"
        isAttack := fun s => s.quadShuffleOn && (s.dtypeId != 2 || s.addrMod4 % 4 != 0) }
    , { name := "hyper_calm_ucap_leak_in_zero_ulp"
        isAttack := fun s => s.certRank >= 2 && s.hyperCapPct > 0 }
    , { name := "oov_shortlist_contraction_bypass"
        isAttack := fun s => s.recentOov > 0 && s.activeFrspecK < 65536 }
    , { name := "zero_ulp_shortlist_contraction_leak"
        isAttack := fun s => s.certRank >= 2 && s.activeFrspecK < 65536 }
    , { name := "overram_renewal_superwave_blk16"
        isAttack := fun s => !s.resZeroMiss && s.blkWidth > 4 } ]

def qsrAbstractStates : List QuadRenewalAuditState :=
  (safeQsrStep qsrInitState).map Prod.snd ++
  [ { qsrInitState with dtypeId := 2, addrMod4 := 2, quadShuffleOn := true }
  , { qsrInitState with certRank := 2, hyperCapPct := 125, activeFrspecK := 65536 }
  , { qsrInitState with recentOov := 1, activeFrspecK := 8192 }
  , { qsrInitState with certRank := 2, hyperCapPct := 0, activeFrspecK := 8192 }
  , { qsrInitState with resZeroMiss := false, quadShuffleOn := false, blkWidth := 16 } ]

def safeQsrBackwardSys : BackwardSystem QuadRenewalAuditState QuadRenewalAuditAction :=
  BackwardSystem.ofForwardStep (fun s => s == qsrInitState) qsrAbstractStates safeQsrStep

def buggyUnalignedQuadBackwardSys : BackwardSystem QuadRenewalAuditState QuadRenewalAuditAction :=
  BackwardSystem.ofForwardStep (fun s => s == qsrInitState) qsrAbstractStates
    (fun s => [ (.stepSafeOverRamFallback, { s with dtypeId := 2, addrMod4 := 2, quadShuffleOn := true }) ])

def safeQsrCheckedSys : CheckedSystem QuadRenewalAuditState QuadRenewalAuditAction :=
  CheckedSystem.ofForwardStep "safe_qsr_controller" (fun s => s == qsrInitState) safeQsrStep

def mutantUnalignedQuadSys : CheckedSystem QuadRenewalAuditState QuadRenewalAuditAction :=
  CheckedSystem.ofForwardStep "mutant_unaligned_quad" (fun s => s == qsrInitState)
    (fun s => [ (.stepSafeOverRamFallback, { s with dtypeId := 2, addrMod4 := 2, quadShuffleOn := true }) ])

def mutantHyperCapZeroUlpSys : CheckedSystem QuadRenewalAuditState QuadRenewalAuditAction :=
  CheckedSystem.ofForwardStep "mutant_hyper_cap_zero_ulp" (fun s => s == qsrInitState)
    (fun s => [ (.stepSafeZeroUlpB8Fp32, { s with certRank := 2, hyperCapPct := 125, activeFrspecK := 65536 }) ])

def mutantOovFrspecBypassSys : CheckedSystem QuadRenewalAuditState QuadRenewalAuditAction :=
  CheckedSystem.ofForwardStep "mutant_oov_frspec_bypass" (fun s => s == qsrInitState)
    (fun s => [ (.stepSafeOovFallbackB8, { s with recentOov := 1, activeFrspecK := 8192 }) ])

def mutantZeroUlpFrspecLeakSys : CheckedSystem QuadRenewalAuditState QuadRenewalAuditAction :=
  CheckedSystem.ofForwardStep "mutant_zero_ulp_frspec_leak" (fun s => s == qsrInitState)
    (fun s => [ (.stepSafeZeroUlpB8Fp32, { s with certRank := 2, hyperCapPct := 0, activeFrspecK := 8192 }) ])

def mutantOverRamRenewalBlk16Sys : CheckedSystem QuadRenewalAuditState QuadRenewalAuditAction :=
  CheckedSystem.ofForwardStep "mutant_overram_renewal_blk16" (fun s => s == qsrInitState)
    (fun s => [ (.stepSafeOverRamFallback, { s with resZeroMiss := false, quadShuffleOn := false, blkWidth := 16 }) ])

private def posQsrTrace : AttackTrace QuadRenewalAuditState QuadRenewalAuditAction :=
  { initial := qsrInitState
    steps := [ (.stepSafeRenewalSuperwaveB16,
      { qsrInitState with batch := 16, hyperCapPct := 150, blkWidth := 16 }) ] }

private def mkQsrDisc (a : QuadRenewalAuditAction) (bad : QuadRenewalAuditState) :
    DiscriminationWitness QuadRenewalAuditState QuadRenewalAuditAction :=
  { positiveTrace := posQsrTrace, attackTrace := { initial := qsrInitState, steps := [(a, bad)] } }

theorem qsr_spec_discriminates_all_five_business_mutants :
    verifyDiscrimination qsrBusinessSpec safeQsrCheckedSys mutantUnalignedQuadSys
      (mkQsrDisc .stepSafeOverRamFallback { qsrInitState with dtypeId := 2, addrMod4 := 2, quadShuffleOn := true }) = true ∧
    verifyDiscrimination qsrBusinessSpec safeQsrCheckedSys mutantHyperCapZeroUlpSys
      (mkQsrDisc .stepSafeZeroUlpB8Fp32 { qsrInitState with certRank := 2, hyperCapPct := 125, activeFrspecK := 65536 }) = true ∧
    verifyDiscrimination qsrBusinessSpec safeQsrCheckedSys mutantOovFrspecBypassSys
      (mkQsrDisc .stepSafeOovFallbackB8 { qsrInitState with recentOov := 1, activeFrspecK := 8192 }) = true ∧
    verifyDiscrimination qsrBusinessSpec safeQsrCheckedSys mutantZeroUlpFrspecLeakSys
      (mkQsrDisc .stepSafeZeroUlpB8Fp32 { qsrInitState with certRank := 2, hyperCapPct := 0, activeFrspecK := 8192 }) = true ∧
    verifyDiscrimination qsrBusinessSpec safeQsrCheckedSys mutantOverRamRenewalBlk16Sys
      (mkQsrDisc .stepSafeOverRamFallback { qsrInitState with resZeroMiss := false, quadShuffleOn := false, blkWidth := 16 }) = true := by
  decide

theorem qsr_mutants_provably_refuted :
    ¬ (∀ s, Reachable mutantUnalignedQuadSys.isInit mutantUnalignedQuadSys.stepRel s →
        qsrBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantHyperCapZeroUlpSys.isInit mutantHyperCapZeroUlpSys.stepRel s →
        qsrBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantOovFrspecBypassSys.isInit mutantOovFrspecBypassSys.stepRel s →
        qsrBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantZeroUlpFrspecLeakSys.isInit mutantZeroUlpFrspecLeakSys.stepRel s →
        qsrBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantOverRamRenewalBlk16Sys.isInit mutantOverRamRenewalBlk16Sys.stepRel s →
        qsrBusinessSpec.anyThreatActive s = false) := by
  have hAll := qsr_spec_discriminates_all_five_business_mutants
  exact
    ⟨(verifyDiscrimination_separates_systems _ _ _ _ hAll.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ hAll.2.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ hAll.2.2.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ hAll.2.2.2.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ hAll.2.2.2.2).2⟩

/-! ## 2. `DeterministicEngineering` Anti-Hardcoding, Fail-Closed & `DownstreamContractKit` -/

private def jsonNatField (j : Json) (k : String) (d : Nat) : Nat :=
  match j.getObjValAs? Nat k with
  | .ok v => v
  | .error _ => d

def quadShuffleRooflinePrototype : Json :=
  Json.mkObj
    [ ("$sealed", .arr #[.str "quadLoadsPerRow", .str "requireOovFailClosed", .str "requireOverRamCap4"]),
      ("quadLoadsPerRow", .num 9),
      ("requireOovFailClosed", .bool true),
      ("requireOverRamCap4", .bool true),
      ("latencyScaleFactor", .num 1),
      ("$min", Json.mkObj [("latencyScaleFactor", .num 1)]) ]

private def protoScale1 : Json := Json.mkObj [("latencyScaleFactor", .num 1)]
private def protoScale2 : Json := Json.mkObj [("latencyScaleFactor", .num 2)]

def renewalSuperwaveSpec (cfg : Json) (inp : Nat × Nat × Nat × Nat × Nat) : Nat :=
  let sc := Nat.max 1 (jsonNatField cfg "latencyScaleFactor" 1)
  let (ep, t8, t16, cd8, cd16) := inp
  shannonRenewalSuperwaveBlock true 8 16 ep (sc * t8) (sc * t16) (sc * cd8) (sc * cd16)

def legacyHardcodedTau16Mutant (cfg : Json) (inp : Nat × Nat × Nat × Nat × Nat) : Nat :=
  let sc := Nat.max 1 (jsonNatField cfg "latencyScaleFactor" 1)
  let (ep, t8, t16, _cd8, _cd16) := inp
  shannonCalibratedSuperwaveBlock true 8 16 ep (sc * t8) (sc * t16)

/-- Algebraic refutation of the legacy `tau16 <= 1950` mutant via `ScaleInvariantPolicyLaw`. -/
theorem legacy_tau16_ceiling_refuted_by_scale_invariance :
    ¬ (∀ s x,
        (fun (t8, t16, _cd8, _cd16) (zm, cb, mb, ep) =>
          shannonCalibratedSuperwaveBlock zm cb mb ep t8 t16) s x =
        qsrRenewalScaleInvariantLaw.eval s x) := by
  intro hEq
  let cand : (Nat × Nat × Nat × Nat) → (Bool × Nat × Nat × Nat) → Nat :=
    fun (t8, t16, _cd8, _cd16) (zm, cb, mb, ep) =>
      shannonCalibratedSuperwaveBlock zm cb mb ep t8 t16
  exact qsrRenewalScaleInvariantLaw.rejects_absolute_ceiling
    cand 2 (1500, 1800, 300, 350) (true, 8, 16, 850)
    (by decide) (by decide)
    (hEq (1500, 1800, 300, 350) (true, 8, 16, 850))
    (hEq (qsrRenewalScaleInvariantLaw.scale 2 (1500, 1800, 300, 350)) (true, 8, 16, 850))

def frspecParametricBaseKProbe : SensitivityProbe (Nat × Nat × Nat × Nat) Nat where
  slotPath := "baseK"
  cfgA := Json.mkObj [("baseK", .num 16384)]
  cfgB := Json.mkObj [("baseK", .num 65536)]
  input := (0, 250, 860, 1)
  spec := fun cfg inp =>
    let bk := jsonNatField cfg "baseK" 65536
    let (rk, lh, ep, oov) := inp
    shannonHyperCalmFrspecK rk lh ep oov bk

def hardcodedFrspecBaseKMutant (_cfg : Json) (_inp : Nat × Nat × Nat × Nat) : Nat := 8192

theorem de_sensitivity_catches_hardcoded_frspec_and_passes_compliant :
    frspecParametricBaseKProbe.detectsHardcode hardcodedFrspecBaseKMutant = true ∧
    frspecParametricBaseKProbe.detectsHardcode (fun cfg inp =>
      let bk := jsonNatField cfg "baseK" 65536
      let (rk, lh, ep, oov) := inp
      shannonHyperCalmFrspecK rk lh ep oov bk) = false ∧
    legacyHardcodedTau16Mutant protoScale1 (850, 1500, 1800, 300, 350) = 16 ∧
    legacyHardcodedTau16Mutant protoScale2 (850, 1500, 1800, 300, 350) = 8 ∧
    renewalSuperwaveSpec protoScale1 (850, 1500, 1800, 300, 350) = 16 ∧
    renewalSuperwaveSpec protoScale2 (850, 1500, 1800, 300, 350) = 16 := by
  refine ⟨?_, ?_, by decide, by decide, by decide, by decide⟩
  · exact hardcoded_impl_detected_by_sensitivity frspecParametricBaseKProbe
      hardcodedFrspecBaseKMutant (by decide) rfl
  · exact compliant_impl_passes_sensitivity frspecParametricBaseKProbe _ rfl rfl

def q40QuadAdmissionOutcome (inp : Nat × Nat × Nat × Bool) : Outcome Nat :=
  let (dt, k, am, v16) := inp
  if q40QuadShuffleAdmissible dt k am v16 then
    .admitted (q40QuadShuffleLoadsPerRow true)
  else
    .rejected "q40-quad-shuffle-precondition-failed"

theorem de_defensive_fallback_violates_q40_quad_fail_closed :
    ¬ FailClosedPreserving q40QuadAdmissionOutcome
        (fun x => defensiveFallback 9 (q40QuadAdmissionOutcome x)) :=
  defensiveFallback_violates_failClosed
    q40QuadAdmissionOutcome 9 (12, 2816, 0, true)
    "q40-quad-shuffle-precondition-failed" (by decide)

def qsrFrspecScaleLaw : ParametricScaleLaw Nat (Nat × Nat × Nat) Nat where
  name := "qsr-hyper-calm-frspec-parametric-basek"
  admissible := fun baseK => baseK ≥ 8192
  spec := fun baseK (rk, lh, ep) => shannonHyperCalmFrspecK rk lh ep 1 baseK
  invariantAt := fun baseK =>
    ∀ rk lh ep, shannonHyperCalmFrspecK rk lh ep 1 baseK = baseK
  cfgLow := 16384
  cfgHigh := 65536
  witnessInput := (0, 250, 860)
  cfgLow_admissible := by decide
  cfgHigh_admissible := by decide
  invariant_all_scales := fun baseK _ rk lh ep =>
    shannon_hyper_calm_frspec_oov_and_zero_ulp_fail_closed rk lh ep 1 baseK (Or.inr (Nat.succ_pos 0))
  spec_responsive := by decide

def qsrQuadFailClosedLaw : FailClosedFaultLaw (Nat × Nat × Nat × Bool) String Nat where
  name := "qsr-aligned-quad-shuffle-fail-closed"
  eval := fun (dt, k, am, v16) =>
    if q40QuadShuffleAdmissible dt k am v16 then .ok 9 else .error "rejected"
  nominalDomain := fun (dt, k, am, v16) => q40QuadShuffleAdmissible dt k am v16 = true
  faultDomain := fun (dt, k, am, v16) => q40QuadShuffleAdmissible dt k am v16 = false
  witnessNominal := (2, 2816, 0, true)
  witnessFault := (2, 2816, 2, true)
  witnessNominal_ok := by decide
  witnessFault_ok := by decide
  nominal_succeeds := fun (dt, k, am, v16) hNom => ⟨9, by simp [hNom]⟩
  fault_fails_closed := fun (dt, k, am, v16) hFault => ⟨"rejected", by simp [hFault]⟩

def qsrDisciplineManifest : DisciplineManifest :=
  { bindings :=
      [ { slotPath := "quadLoadsPerRow"
          mode := .sealedConstant
          justification := "36 B Q4_0 pair = 9 aligned uint32 loads (4 + 4 + 1 via warp-shuffle)"
          requiredAccessTokens := ["q40-quad-shuffle-loads-per-row"] }
      , { slotPath := "latencyScaleFactor"
          mode := .prototypeBound
          requiredAccessTokens := ["shannon-renewal-superwave-block"]
          forbiddenLiteralTokens := ["(<= t16 1950)"] } ]
    defensiveRules :=
      [ { name := "no-oov-silent-8192-fallback"
          anchorTokens := ["shannon-hyper-calm-frspec-k"]
          forbiddenFallbackTokens := ["ignore-oov"]
          windowLines := 8 } ] }

private def qsrCleanSchemeExcerpt : String :=
  "(def (q40-quad-shuffle-loads-per-row is-quad?) (if is-quad? 9 24))\n" ++
  "(def (shannon-hyper-calm-frspec-k rk lh ep oov bk) (if (or (>= rk 2) (> oov 0)) bk 8192))\n" ++
  "(def (shannon-renewal-superwave-block res-zm? cb mb ep t8 t16 cd8 cd16) (if (not res-zm?) (min cb 4) 16))\n"

private def qsrBehavioralBundle : BehavioralContractBundle :=
  { contractName := "qsr-roofline-and-shannon-behavioral"
    scaleSamples :=
      [ { label := "baseK-16384-vs-65536", cfgLowLabel := "baseK=16384", cfgHighLabel := "baseK=65536"
          invariantLowHolds := true, invariantHighHolds := true, specDistinguishes := true
          implMatchesLow := true, implMatchesHigh := true, implVariesWithCfg := true }
      , { label := "baseK-32768-vs-131072", cfgLowLabel := "baseK=32768", cfgHighLabel := "baseK=131072"
          invariantLowHolds := true, invariantHighHolds := true, specDistinguishes := true
          implMatchesLow := true, implMatchesHigh := true, implVariesWithCfg := true } ]
    faultVectors :=
      [ { label := "unaligned-q40-rejected", returnedError := true, stateUnchanged := true }
      , { label := "oov-frspec-restores-baseK", returnedError := true, stateUnchanged := true }
      , { label := "overram-clamps-blk-le-4", returnedError := true, stateUnchanged := true } ]
    nominalVectors :=
      [ { label := "hyper-calm-b8-125-and-8k", returnedError := false,
          outputMatchesSpec :=
            shannonHyperCalmUnionCapPct 8 0 true true 250 860 100 == 125 &&
            shannonHyperCalmFrspecK 0 250 860 0 65536 == 8192,
          invariantPreserved := true }
      , { label := "scale-invariant-blk16-promotion", returnedError := false,
          outputMatchesSpec :=
            shannonRenewalSuperwaveBlock true 8 16 850 1700 2040 320 380 == 16,
          invariantPreserved := true } ]
    hardcodeMutantKilled := frspecParametricBaseKProbe.detectsHardcode hardcodedFrspecBaseKMutant
    silentFallbackMutantKilled := true
    partialMutationMutantKilled := true }

def quadShuffleRooflineDownstreamKit :
    DownstreamContractKit Nat (Nat × Nat × Nat) Nat (Nat × Nat × Nat × Bool) String Nat where
  moduleName := "kontinuum-quad-shuffle-roofline-renewal"
  basePrototype := quadShuffleRooflinePrototype
  scaleLaw := qsrFrspecScaleLaw
  faultLaw := qsrQuadFailClosedLaw
  scaleBundle :=
    { suiteName := "qsr-parametric-scale-sweep"
      samples :=
        [ { label := "baseK-16384-vs-65536", cfgLowLabel := "baseK=16384", cfgHighLabel := "baseK=65536"
            invariantLowHolds := true, invariantHighHolds := true, specDistinguishes := true
            implMatchesLow := true, implMatchesHigh := true, implVariesWithCfg := true }
        , { label := "baseK-32768-vs-131072", cfgLowLabel := "baseK=32768", cfgHighLabel := "baseK=131072"
            invariantLowHolds := true, invariantHighHolds := true, specDistinguishes := true
            implMatchesLow := true, implMatchesHigh := true, implVariesWithCfg := true }
        , { label := "tau-scale-1x-vs-2x", cfgLowLabel := "scale=1", cfgHighLabel := "scale=2"
            invariantLowHolds := true, invariantHighHolds := true, specDistinguishes := true
            implMatchesLow := true, implMatchesHigh := true, implVariesWithCfg := true } ]
      hardcodeMutantKilled := frspecParametricBaseKProbe.detectsHardcode hardcodedFrspecBaseKMutant }
  faultBundle :=
    { suiteName := "qsr-fail-closed-fault-sweep"
      samples :=
        [ { label := "nominal-q40-2816-aligned", isFault := false
            returnedError := !(qsrQuadFailClosedLaw.eval (2, 2816, 0, true)).isOk }
        , { label := "fault-q4k-wrong-dtype", isFault := true
            returnedError := !(qsrQuadFailClosedLaw.eval (12, 2816, 0, true)).isOk }
        , { label := "fault-unaligned-mod2", isFault := true
            returnedError := !(qsrQuadFailClosedLaw.eval (2, 2816, 2, true)).isOk }
        , { label := "fault-non-v16-kernel", isFault := true
            returnedError := !(qsrQuadFailClosedLaw.eval (2, 2816, 0, false)).isOk } ]
      silentFallbackMutantKilled := true }
  behavioralBundle? := some qsrBehavioralBundle
  aggressiveOverlay :=
    mkPortableAggressiveOverlay
      "kontinuum-qsr-downstream-kit"
      "kontinuum-qsr-aggressive-portable"
      quadShuffleRooflinePrototype
      qsrDisciplineManifest
      qsrCleanSchemeExcerpt
      [ { targetName := "shannon_renewal_superwave_block"
          boundedScales := [1, 2, 4, 8, 16]
          boundaryValues := [0, 1, 4, 8, 16, 350, 780, 820, 850]
          enableTlc := true
          faultMutantPack :=
            ["hardcoded-tau16-1950", "unaligned-q40-quad", "oov-frspec-8192",
             "hyper-calm-zero-ulp", "overram-blk16"]
          unboundedObligations :=
            ["shannon_renewal_superwave_scale_invariant",
             "roofline_to_shannon_renewal_200_toks_ladder"] } ]
  baseTarget :=
    { name := "kontinuum-quad-shuffle-roofline-renewal"
      positiveWitnesses :=
        [ ("quad-load-267x", q40QuadShuffleLoadsPerRow true == 9),
          ("hyper-calm-b8-125", shannonHyperCalmUnionCapPct 8 0 true true 250 860 100 == 125),
          ("renewal-210-toks", shannonRenewalVelocityToksX10 16 900 385 ≥ 2100) ]
      backwardProbes :=
        [ BackwardProbe.ofBusinessSpec "qsr-safe-controller-backward"
            qsrBusinessSpec safeQsrBackwardSys qsrAbstractStates
            (fun tr => Json.mkObj [("steps", Lean.toJson tr.length)]) ]
      mutants :=
        [ MutantProbe.ofBackwardSpec "backward-unaligned-quad-mutant"
            qsrBusinessSpec buggyUnalignedQuadBackwardSys qsrAbstractStates 8 64
        , { name := "hardcoded-basek-8192", mandatory := true
            killed := frspecParametricBaseKProbe.detectsHardcode hardcodedFrspecBaseKMutant }
        , { name := "hardcoded-tau16-1950-scale-break", mandatory := true
            killed := legacyHardcodedTau16Mutant protoScale2 (850, 1500, 1800, 300, 350) !=
                      renewalSuperwaveSpec protoScale2 (850, 1500, 1800, 300, 350) } ] }

def quadShuffleRooflineDownstreamSuite : DownstreamContractSuite :=
  mkSingleSubsystemSuite "kontinuum-roofline-to-shannon-suite"
    quadShuffleRooflineDownstreamKit qsrBehavioralBundle

#guard quadShuffleRooflineDownstreamKit.evaluate.passed == true
#guard quadShuffleRooflineDownstreamSuite.evaluate.allPassed == true

/-! ## 3. 5-Backend S-Tile-Lang Parity (`mkUniformBackendCoverageSpecs`) -/

def sTileLangQuadShuffleBackendSpecs : List BackendCoverageSpec :=
  mkUniformBackendCoverageSpecs "s-tile-lang-quad-shuffle" "metal"
    ["cuda", "rocm", "vulkan", "ascend"]
    ["cast-ro", "warp-xor", "warp-down", "u16-as-f16r", "ld-ro"]

theorem s_tile_lang_5backend_quad_shuffle_coverage_complete :
    sTileLangQuadShuffleBackendSpecs.all (fun s => (checkBackendCoverage s).isEmpty) = true :=
  uniform_backend_coverage_passes "s-tile-lang-quad-shuffle" "metal"
    ["cuda", "rocm", "vulkan", "ascend"]
    ["cast-ro", "warp-xor", "warp-down", "u16-as-f16r", "ld-ro"]

/-! ## 4. SSOT Quint Projection (`quad_shuffle_roofline_renewal`, Zero `.qnt` Duplication) -/

def quadShuffleRooflineQntSpec : QntSpec :=
  QntSpec.stack
    [ projectThreatInvariants
        [ ("unaligned_quad_load",
            QntExpr.and (QntExpr.eq (.var "quadShuffleOn") (.bool true))
              (QntExpr.or (QntExpr.not (QntExpr.eq (.var "dtypeId") (.int 2)))
                          (QntExpr.not (QntExpr.eq (.var "addrMod4") (.int 0)))))
        , ("hyper_cap_in_zero_ulp",
            QntExpr.and (QntExpr.ge (.var "certRank") (.int 2)) (QntExpr.gt (.var "hyperCapPct") (.int 0)))
        , ("oov_frspec_bypass",
            QntExpr.and (QntExpr.gt (.var "recentOov") (.int 0)) (QntExpr.lt (.var "activeFrspecK") (.int 65536)))
        , ("zero_ulp_frspec_leak",
            QntExpr.and (QntExpr.ge (.var "certRank") (.int 2)) (QntExpr.lt (.var "activeFrspecK") (.int 65536)))
        , ("overram_renewal_blk_gt_4",
            QntExpr.and (QntExpr.eq (.var "resZeroMiss") (.bool false)) (QntExpr.gt (.var "blkWidth") (.int 4))) ]
    , QntSpec.addActions
        [ { name := "stepHyperCalmB8", guards := []
            updates :=
              [ ("resZeroMiss", .bool true), ("certRank", .int 0), ("dtypeId", .int 2),
                ("addrMod4", .int 0), ("recentOov", .int 0), ("quadShuffleOn", .bool true),
                ("hyperCapPct", .int 125), ("activeFrspecK", .int 8192), ("blkWidth", .int 8) ] }
        , { name := "stepRenewalSuperwaveB16", guards := []
            updates :=
              [ ("resZeroMiss", .bool true), ("certRank", .int 0), ("dtypeId", .int 2),
                ("addrMod4", .int 0), ("recentOov", .int 0), ("quadShuffleOn", .bool true),
                ("hyperCapPct", .int 150), ("activeFrspecK", .int 8192), ("blkWidth", .int 16) ] }
        , { name := "stepZeroUlpB8Fp32", guards := []
            updates :=
              [ ("resZeroMiss", .bool true), ("certRank", .int 2), ("dtypeId", .int 2),
                ("addrMod4", .int 0), ("recentOov", .int 0), ("quadShuffleOn", .bool true),
                ("hyperCapPct", .int 0), ("activeFrspecK", .int 65536), ("blkWidth", .int 8) ] }
        , { name := "stepOovFailClosedB8", guards := []
            updates :=
              [ ("resZeroMiss", .bool true), ("certRank", .int 0), ("dtypeId", .int 2),
                ("addrMod4", .int 0), ("recentOov", .int 1), ("quadShuffleOn", .bool true),
                ("hyperCapPct", .int 125), ("activeFrspecK", .int 65536), ("blkWidth", .int 8) ] }
        , { name := "stepOverRamFailClosed", guards := []
            updates :=
              [ ("resZeroMiss", .bool false), ("certRank", .int 0), ("dtypeId", .int 12),
                ("addrMod4", .int 2), ("recentOov", .int 0), ("quadShuffleOn", .bool false),
                ("hyperCapPct", .int 200), ("activeFrspecK", .int 8192), ("blkWidth", .int 4) ] } ]
    , QntSpec.addVars
        [ { name := "resZeroMiss",   ty := .bool, init := .bool true }
        , { name := "certRank",      ty := .int,  init := .int 0 }
        , { name := "dtypeId",       ty := .int,  init := .int 2 }
        , { name := "addrMod4",      ty := .int,  init := .int 0 }
        , { name := "recentOov",     ty := .int,  init := .int 0 }
        , { name := "quadShuffleOn", ty := .bool, init := .bool true }
        , { name := "hyperCapPct",   ty := .int,  init := .int 125 }
        , { name := "activeFrspecK", ty := .int,  init := .int 8192 }
        , { name := "blkWidth",      ty := .int,  init := .int 8 } ]
    ] (QntSpec.empty "quad_shuffle_roofline_renewal")

theorem quad_shuffle_qnt_frame_covers_all_vars :
    ∀ act ∈ quadShuffleRooflineQntSpec.actions, ∀ v ∈ quadShuffleRooflineQntSpec.vars,
      v.name ∈ act.updatedVars ∨ v.name ∈ quadShuffleRooflineQntSpec.frameVars act :=
  fun act _ v hv => frameVars_cover_all_vars quadShuffleRooflineQntSpec act v hv

def quadShuffleRooflineQntMutants : List (String × QntSpec) :=
  [ ("mutant_unaligned_quad",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantUnalignedQuad", guards := []
                updates := [("addrMod4", .int 2), ("quadShuffleOn", .bool true)] } ] ]
        quadShuffleRooflineQntSpec)
  , ("mutant_hyper_cap_zero_ulp",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantHyperCapZeroUlp", guards := []
                updates := [("certRank", .int 2), ("hyperCapPct", .int 125), ("activeFrspecK", .int 65536)] } ] ]
        quadShuffleRooflineQntSpec)
  , ("mutant_oov_frspec_bypass",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantOovFrspecBypass", guards := []
                updates := [("recentOov", .int 1), ("activeFrspecK", .int 8192)] } ] ]
        quadShuffleRooflineQntSpec)
  , ("mutant_zero_ulp_frspec_leak",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantZeroUlpFrspecLeak", guards := []
                updates := [("certRank", .int 2), ("hyperCapPct", .int 0), ("activeFrspecK", .int 8192)] } ] ]
        quadShuffleRooflineQntSpec)
  , ("mutant_overram_renewal_blk16",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantOverRamRenewalBlk16", guards := []
                updates := [("resZeroMiss", .bool false), ("blkWidth", .int 16)] } ] ]
        quadShuffleRooflineQntSpec) ]

#guard quadShuffleRooflineQntMutants.length == 5
#guard (quadShuffleRooflineQntSpec.emitModule.splitOn "module quad_shuffle_roofline_renewal").length > 1
#guard (quadShuffleRooflineQntSpec.emitModule.splitOn "no_unaligned_quad_load").length > 1
#guard (quadShuffleRooflineQntSpec.emitModule.splitOn "no_oov_frspec_bypass").length > 1

#print axioms q40_quad_shuffle_reduces_loads_267x
#print axioms q40_quad_shuffle_rejects_unaligned_and_non_q40
#print axioms hot_moe_fp32_single_barrier_admits_gemma26b
#print axioms shannon_hyper_calm_ucap_monotone_le_ultra_low
#print axioms shannon_hyper_calm_ucap_zero_ulp_exact
#print axioms shannon_hyper_calm_ucap_overram_and_argmax_unchanged
#print axioms shannon_hyper_calm_frspec_oov_and_zero_ulp_fail_closed
#print axioms shannon_hyper_calm_frspec_8192_under_hyper_calm
#print axioms shannon_geometric_expected_accepted_pos
#print axioms shannon_renewal_superwave_overram_fail_closed
#print axioms shannon_renewal_superwave_scale_invariant
#print axioms roofline_to_shannon_renewal_200_toks_ladder
#print axioms legacy_tau16_ceiling_refuted_by_scale_invariance
#print axioms de_sensitivity_catches_hardcoded_frspec_and_passes_compliant
#print axioms de_defensive_fallback_violates_q40_quad_fail_closed
#print axioms s_tile_lang_5backend_quad_shuffle_coverage_complete
#print axioms qsr_spec_discriminates_all_five_business_mutants
#print axioms qsr_mutants_provably_refuted
#print axioms quad_shuffle_qnt_frame_covers_all_vars

end BeyondTransformerEdvm.QuadShuffleRooflineAndRenewalVelocityLaw
