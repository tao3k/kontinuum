import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 12:
`Homoiconic Self-Evolving Narrow-Waist 3-DSL Inference Organism × Quarantined
Shadow Isolation × Live Proto-Ascent-TC -> DRed -> EMUU-KV × Zero-Sidecar Org-Babel
SSOT Re-Verification` (`IcsHomoiconicDslSelfEvolutionSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsHomoiconicDslSelfEvolution

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law12State where
  orgSsotRuleBlocks        : Nat
  quarantinedRules         : Nat
  activePersistentRules    : Nat
  excisedZeroByteRules     : Nat
  shadowHitsObserved       : Nat
  liveRuleDefeatsApplied   : Nat
  activeRuleFootprintBytes : Nat
  sensorOrSelfEndorseErr   : Nat
  quarantinedLiveActErr    : Nat
  lowAuthRuleDefeatErr     : Nat
  ghostDefeatAfterGcErr    : Nat
  unsafeSexprEvalErr       : Nat
  crossTenantRuleBleedErr  : Nat

inductive Law12Effect where
  | ingestLlmDslCalibratedToQuarantine (bytes : Nat)
  | shadowObserveQuarantinedRule (hits : Nat)
  | independentRank3GraduateRule
  | executeActiveRuleIntoDredAndEmmuKv (defeats : Nat)
  | refuteOrGcRuleToZeroBytes (freedBytes : Nat) (fromActive : Bool)
  | coldRestartRehydrateOrgSsot

def law12Inv (s : Law12State) : Prop :=
  s.sensorOrSelfEndorseErr = 0 ∧
  s.quarantinedLiveActErr = 0 ∧
  s.lowAuthRuleDefeatErr = 0 ∧
  s.ghostDefeatAfterGcErr = 0 ∧
  s.unsafeSexprEvalErr = 0 ∧
  s.crossTenantRuleBleedErr = 0

def law12Auth (s : Law12State) : Law12Effect → Prop
  | .ingestLlmDslCalibratedToQuarantine b => b > 0
  | .shadowObserveQuarantinedRule h => s.quarantinedRules > 0 ∧ h > 0
  | .independentRank3GraduateRule => s.quarantinedRules > 0
  | .executeActiveRuleIntoDredAndEmmuKv d => s.activePersistentRules > 0 ∧ d > 0
  | .refuteOrGcRuleToZeroBytes fb fromAct =>
      fb ≤ s.activeRuleFootprintBytes ∧
      (if fromAct then s.activePersistentRules > 0 else s.quarantinedRules > 0)
  | .coldRestartRehydrateOrgSsot => s.orgSsotRuleBlocks > 0

def law12Next (s : Law12State) : Law12Effect → Law12State
  | .ingestLlmDslCalibratedToQuarantine b =>
      { s with
        orgSsotRuleBlocks        := s.orgSsotRuleBlocks + 1,
        quarantinedRules         := s.quarantinedRules + 1,
        activeRuleFootprintBytes := s.activeRuleFootprintBytes + b }
  | .shadowObserveQuarantinedRule h =>
      { s with shadowHitsObserved := s.shadowHitsObserved + h }
  | .independentRank3GraduateRule =>
      { s with
        quarantinedRules      := s.quarantinedRules - 1,
        activePersistentRules := s.activePersistentRules + 1 }
  | .executeActiveRuleIntoDredAndEmmuKv d =>
      { s with liveRuleDefeatsApplied := s.liveRuleDefeatsApplied + d }
  | .refuteOrGcRuleToZeroBytes fb fromAct =>
      { s with
        activePersistentRules    := if fromAct then s.activePersistentRules - 1 else s.activePersistentRules,
        quarantinedRules         := if fromAct then s.quarantinedRules else s.quarantinedRules - 1,
        excisedZeroByteRules     := s.excisedZeroByteRules + 1,
        activeRuleFootprintBytes := s.activeRuleFootprintBytes - fb }
  | .coldRestartRehydrateOrgSsot => s

def law12Init : Law12State :=
  { orgSsotRuleBlocks        := 0,
    quarantinedRules         := 0,
    activePersistentRules    := 0,
    excisedZeroByteRules     := 0,
    shadowHitsObserved       := 0,
    liveRuleDefeatsApplied   := 0,
    activeRuleFootprintBytes := 0,
    sensorOrSelfEndorseErr   := 0,
    quarantinedLiveActErr    := 0,
    lowAuthRuleDefeatErr     := 0,
    ghostDefeatAfterGcErr    := 0,
    unsafeSexprEvalErr       := 0,
    crossTenantRuleBleedErr  := 0 }

@[instance_reducible]
def law12Protocol : Protocol Law12State Law12Effect where
  inv        := law12Inv
  authorized := law12Auth
  transition := fun s e s' => s' = law12Next s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6⟩
    cases e <;> exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem law12Init_inv : law12Inv law12Init := by
  simp [law12Inv, law12Init]

theorem law12_homoiconic_dsl_self_evolution_unbounded_trace_sound
    {s0 s1 : Law12State} {tr : List Law12Effect}
    (hinit : law12Protocol.inv s0)
    (htr : AuthorizedTrace law12Protocol.toEffectSystem s0 tr s1) :
    law12Inv s1 :=
  law12Protocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "law12HomoiconicDslSelfEvolutionLifecycleRun",
            steps :=
              [ .call "actIngestCalibratedLlmDslRuleToQuarantine" [],
                .expect (.conj [(v "orgSsotRuleBlocks").eq (.int 1), (v "quarantinedRules").eq (.int 1), (v "activeRuleFootprintBytes").eq (.int 64), v "invAll"]),
                .call "actShadowObserveQuarantinedRuleZeroKvMutation" [],
                .expect (.conj [(v "shadowHitsObserved").eq (.int 1), (v "liveRuleDefeatsApplied").eq (.int 0), v "invAll"]),
                .call "actIndependentRank3GraduateQuarantinedRule" [],
                .expect (.conj [(v "quarantinedRules").eq (.int 0), (v "activePersistentRules").eq (.int 1), v "invAll"]),
                .call "actExecuteActiveRuleIntoDredAndGpuEmmuKv" [],
                .expect (.conj [(v "liveRuleDefeatsApplied").eq (.int 1), v "invAll"]),
                .call "actColdRestartRehydrateOrgBabelSsotRules" [],
                .expect (.conj [(v "orgSsotRuleBlocks").eq (.int 1), (v "activePersistentRules").eq (.int 1), v "invAll"]),
                .call "actRefuteActiveRuleToZeroBytesAndReviveNodes" [],
                .expect (.conj [(v "activePersistentRules").eq (.int 0), (v "excisedZeroByteRules").eq (.int 1), (v "activeRuleFootprintBytes").eq (.int 0), v "invAll"]),
                .call "actIngestCalibratedLlmDslRuleToQuarantine" [],
                .call "actGcIdleQuarantinedRuleToZeroBytes" [],
                .expect (.conj [(v "quarantinedRules").eq (.int 0), (v "excisedZeroByteRules").eq (.int 2), (v "activeRuleFootprintBytes").eq (.int 0), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invNoSensorSpoofOrSelfEndorsement",
            expr := (v "sensorOrSelfEndorseErr").eq (.int 0) },
          { name := "invQuarantinedShadowIsolation",
            expr := (v "quarantinedLiveActErr").eq (.int 0) },
          { name := "invRuleAuthorityDominance",
            expr := (v "lowAuthRuleDefeatErr").eq (.int 0) },
          { name := "invZeroGhostDefeatAfterRefuteOrGc",
            expr := (v "ghostDefeatAfterGcErr").eq (.int 0) },
          { name := "invFailClosedZeroEvalSexprCalibration",
            expr := (v "unsafeSexprEvalErr").eq (.int 0) },
          { name := "invCrossTenantRuleFence",
            expr := (v "crossTenantRuleBleedErr").eq (.int 0) },
          { name := "invNonnegativeRuleFootprintAndCounts",
            expr := .conj [(v "quarantinedRules").ge (.int 0),
                           (v "activePersistentRules").ge (.int 0),
                           (v "activeRuleFootprintBytes").ge (.int 0)] } ],
      QntSpec.addActions
        [ { name := "actIngestCalibratedLlmDslRuleToQuarantine",
            guards := [(v "orgSsotRuleBlocks").lt (.int 6)],
            updates :=
              [ ("orgSsotRuleBlocks", (v "orgSsotRuleBlocks").add (.int 1)),
                ("quarantinedRules", (v "quarantinedRules").add (.int 1)),
                ("activeRuleFootprintBytes", (v "activeRuleFootprintBytes").add (.int 64)) ] },
          { name := "actShadowObserveQuarantinedRuleZeroKvMutation",
            guards :=
              [ (v "quarantinedRules").gt (.int 0),
                (v "shadowHitsObserved").lt (.int 16) ],
            updates :=
              [ ("shadowHitsObserved", (v "shadowHitsObserved").add (.int 1)) ] },
          { name := "actIndependentRank3GraduateQuarantinedRule",
            guards := [(v "quarantinedRules").gt (.int 0)],
            updates :=
              [ ("quarantinedRules", (v "quarantinedRules").sub (.int 1)),
                ("activePersistentRules", (v "activePersistentRules").add (.int 1)) ] },
          { name := "actExecuteActiveRuleIntoDredAndGpuEmmuKv",
            guards :=
              [ (v "activePersistentRules").gt (.int 0),
                (v "liveRuleDefeatsApplied").lt (.int 16) ],
            updates :=
              [ ("liveRuleDefeatsApplied", (v "liveRuleDefeatsApplied").add (.int 1)) ] },
          { name := "actRefuteActiveRuleToZeroBytesAndReviveNodes",
            guards :=
              [ (v "activePersistentRules").gt (.int 0),
                (v "activeRuleFootprintBytes").ge (.int 64) ],
            updates :=
              [ ("activePersistentRules", (v "activePersistentRules").sub (.int 1)),
                ("excisedZeroByteRules", (v "excisedZeroByteRules").add (.int 1)),
                ("activeRuleFootprintBytes", (v "activeRuleFootprintBytes").sub (.int 64)) ] },
          { name := "actGcIdleQuarantinedRuleToZeroBytes",
            guards :=
              [ (v "quarantinedRules").gt (.int 0),
                (v "activeRuleFootprintBytes").ge (.int 64) ],
            updates :=
              [ ("quarantinedRules", (v "quarantinedRules").sub (.int 1)),
                ("excisedZeroByteRules", (v "excisedZeroByteRules").add (.int 1)),
                ("activeRuleFootprintBytes", (v "activeRuleFootprintBytes").sub (.int 64)) ] },
          { name := "actColdRestartRehydrateOrgBabelSsotRules",
            guards := [(v "orgSsotRuleBlocks").gt (.int 0)],
            updates := [] } ],
      QntSpec.addVars
        [ { name := "orgSsotRuleBlocks",        ty := .int, init := .int 0 },
          { name := "quarantinedRules",         ty := .int, init := .int 0 },
          { name := "activePersistentRules",    ty := .int, init := .int 0 },
          { name := "excisedZeroByteRules",     ty := .int, init := .int 0 },
          { name := "shadowHitsObserved",       ty := .int, init := .int 0 },
          { name := "liveRuleDefeatsApplied",   ty := .int, init := .int 0 },
          { name := "activeRuleFootprintBytes", ty := .int, init := .int 0 },
          { name := "sensorOrSelfEndorseErr",   ty := .int, init := .int 0 },
          { name := "quarantinedLiveActErr",    ty := .int, init := .int 0 },
          { name := "lowAuthRuleDefeatErr",     ty := .int, init := .int 0 },
          { name := "ghostDefeatAfterGcErr",    ty := .int, init := .int 0 },
          { name := "unsafeSexprEvalErr",       ty := .int, init := .int 0 },
          { name := "crossTenantRuleBleedErr",  ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_homoiconic_dsl_self_evolution_spec")

def neg1SensorSpoofOrSelfEndorsementGraduates : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_sensor_spoof_or_self_endorsement_graduates"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitSensorRuleOrAllowProposerSelfEndorse",
          guards := [(v "sensorOrSelfEndorseErr").eq (.int 0)],
          updates :=
            [ ("sensorOrSelfEndorseErr", (v "sensorOrSelfEndorseErr").add (.int 1)) ] } ]

def neg2QuarantinedRuleMutatesLiveGpuEmmuKv : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_quarantined_rule_mutates_live_gpu_emmu_kv"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyActuateQuarantinedRuleDirectlyIntoDredAndKv",
          guards := [(v "quarantinedLiveActErr").eq (.int 0)],
          updates :=
            [ ("quarantinedLiveActErr", (v "quarantinedLiveActErr").add (.int 1)) ] } ]

def neg3LowAuthRuleDefeatsRankARootInvariant : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_low_auth_rule_defeats_rank_a_root_invariant"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAllowAuthority2RuleToDefeatRankAInvariant",
          guards := [(v "lowAuthRuleDefeatErr").eq (.int 0)],
          updates :=
            [ ("lowAuthRuleDefeatErr", (v "lowAuthRuleDefeatErr").add (.int 1)) ] } ]

def neg4RefutedOrGcRuleLeavesGhostDefeatInKv : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_refuted_or_gc_rule_leaves_ghost_defeat_in_kv"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyRetainGhostDefeatAfterRuleExcision",
          guards := [(v "ghostDefeatAfterGcErr").eq (.int 0)],
          updates :=
            [ ("ghostDefeatAfterGcErr", (v "ghostDefeatAfterGcErr").add (.int 1)) ] } ]

def neg5UnsafeEvalOrMalformedSexprAdmitted : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_unsafe_eval_or_malformed_sexpr_admitted"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAcceptEvalOrExcessCloseParenDsl",
          guards := [(v "unsafeSexprEvalErr").eq (.int 0)],
          updates :=
            [ ("unsafeSexprEvalErr", (v "unsafeSexprEvalErr").add (.int 1)) ] } ]

def neg6CrossTenantRuleBleedsAcrossTenants : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_cross_tenant_rule_bleeds_across_tenants"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyFireTenantARuleAgainstTenantBNode",
          guards := [(v "crossTenantRuleBleedErr").eq (.int 0)],
          updates :=
            [ ("crossTenantRuleBleedErr", (v "crossTenantRuleBleedErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1SensorSpoofOrSelfEndorsementGraduates.vars = positiveSpec.vars ∧
    neg1SensorSpoofOrSelfEndorsementGraduates.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2QuarantinedRuleMutatesLiveGpuEmmuKv.vars = positiveSpec.vars ∧
    neg2QuarantinedRuleMutatesLiveGpuEmmuKv.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3LowAuthRuleDefeatsRankARootInvariant.vars = positiveSpec.vars ∧
    neg3LowAuthRuleDefeatsRankARootInvariant.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4RefutedOrGcRuleLeavesGhostDefeatInKv.vars = positiveSpec.vars ∧
    neg4RefutedOrGcRuleLeavesGhostDefeatInKv.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5UnsafeEvalOrMalformedSexprAdmitted.vars = positiveSpec.vars ∧
    neg5UnsafeEvalOrMalformedSexprAdmitted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6CrossTenantRuleBleedsAcrossTenants.vars = positiveSpec.vars ∧
    neg6CrossTenantRuleBleedsAcrossTenants.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_homoiconic_dsl_self_evolution_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHomoiconicDslSelfEvolutionSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1SensorSpoofOrSelfEndorsementGraduates,
      neg2QuarantinedRuleMutatesLiveGpuEmmuKv,
      neg3LowAuthRuleDefeatsRankARootInvariant,
      neg4RefutedOrGcRuleLeavesGhostDefeatInKv,
      neg5UnsafeEvalOrMalformedSexprAdmitted,
      neg6CrossTenantRuleBleedsAcrossTenants ]
  deltaBase := some "ics_homoiconic_dsl_self_evolution_base"

end Kontinuum.QuintProjection.IcsHomoiconicDslSelfEvolution
