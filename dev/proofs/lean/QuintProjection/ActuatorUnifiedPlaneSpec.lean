import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for:
1. Decode-Actuator Optional Super32 Wave Hook Lifecycle
2. Unified Serving-Plane Managed Anti-Entropy Trace-JIT Lifecycle

Auto-frames all 29 state variables across 7 actions (eliminating ~180 lines of
manual framing), derives 4 kernel-checked oracle-preserving red-team delta
mutants (`emitDeltaSuite`), and emits companion `.extension` test suite
(`actuator_unified_plane_adversarial.qnt`).
-/

namespace Kontinuum.QuintProjection.ActuatorUnifiedPlane

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def baseVars : List QntVar :=
  [ { name := "hookAttached", ty := .bool, init := .bool false },
    { name := "hookEnabled", ty := .bool, init := .bool false },
    { name := "rewriterInstalled", ty := .bool, init := .bool false },
    { name := "prevRewriterId", ty := .int, init := .int 10 },
    { name := "activeRewriterId", ty := .int, init := .int 10 },
    { name := "super32RewriterId", ty := .int, init := .int 99 },
    { name := "kvWriteEpoch", ty := .int, init := .int 1 },
    { name := "kvCompactionEpoch", ty := .int, init := .int 1 },
    { name := "boundsWriteEpoch", ty := .int, init := .int 0 },
    { name := "boundsCompactionEpoch", ty := .int, init := .int 0 },
    { name := "kvLen", ty := .int, init := .int 128 },
    { name := "swaWindow", ty := .int, init := .int 512 },
    { name := "actuatorRewriteWaves", ty := .int, init := .int 0 },
    { name := "actuatorBypassWaves", ty := .int, init := .int 0 },
    { name := "actuatorRollbacks", ty := .int, init := .int 0 },
    { name := "registeredPeers", ty := .int, init := .int 0 },
    { name := "maxPeers", ty := .int, init := .int 16 },
    { name := "peerConsecFailures", ty := .int, init := .int 0 },
    { name := "peerBackoffMs", ty := .int, init := .int 0 },
    { name := "peerMaxBackoffMs", ty := .int, init := .int 8000 },
    { name := "unifiedTicksRun", ty := .int, init := .int 0 },
    { name := "unifiedSelfHeals", ty := .int, init := .int 0 },
    { name := "unifiedRejected403", ty := .int, init := .int 0 },
    { name := "unifiedRejected400", ty := .int, init := .int 0 },
    { name := "unifiedPoisoned", ty := .int, init := .int 0 },
    { name := "actuatorBatchOrEpochViolations", ty := .int, init := .int 0 },
    { name := "actuatorRewriterLeakViolations", ty := .int, init := .int 0 },
    { name := "unifiedFirewallViolations", ty := .int, init := .int 0 },
    { name := "unifiedPeerCapOrPoisonViolations", ty := .int, init := .int 0 } ]

def actAttach : QntAction where
  name := "stepAttachSuper32Hook"
  updates :=
    [ ("hookAttached", .bool true),
      ("hookEnabled", .bool true),
      ("rewriterInstalled", .bool true),
      ("prevRewriterId", QntExpr.ite (v "rewriterInstalled") (v "prevRewriterId") (v "activeRewriterId")),
      ("activeRewriterId", v "super32RewriterId"),
      ("boundsWriteEpoch", v "kvWriteEpoch"),
      ("boundsCompactionEpoch", v "kvCompactionEpoch") ]

def actDisableUnwind : QntAction where
  name := "stepDisableOrUnwindSuper32Hook"
  updates :=
    [ ("hookEnabled", .bool false),
      ("rewriterInstalled", .bool false),
      ("activeRewriterId", v "prevRewriterId") ]

def actWave : QntAction where
  name := "stepActuatorWave"
  params :=
    [ { name := "batch", ty := .int, domain := .setLit [.int 1, .int 4, .int 8] },
      { name := "syncBeforeDispatch", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "isSwa", ty := .bool, domain := .setLit [.bool true, .bool false] } ]
  lets :=
    [ ("activeHook", .conj [v "hookAttached", v "hookEnabled", v "rewriterInstalled"]),
      ("syncNow", .conj [v "activeHook", QntExpr.eq (v "batch") (.int 1), v "syncBeforeDispatch"]),
      ("effBoundsW", QntExpr.ite (v "syncNow") (v "kvWriteEpoch") (v "boundsWriteEpoch")),
      ("effBoundsC", QntExpr.ite (v "syncNow") (v "kvCompactionEpoch") (v "boundsCompactionEpoch")),
      ("linearOk", QntExpr.or (QntExpr.not (v "isSwa")) (QntExpr.le (v "kvLen") (v "swaWindow"))),
      ("admitted", .conj
        [ v "activeHook", QntExpr.eq (v "batch") (.int 1), v "linearOk",
          QntExpr.eq (v "effBoundsW") (v "kvWriteEpoch"),
          QntExpr.eq (v "effBoundsC") (v "kvCompactionEpoch") ]) ]
  guards := [QntExpr.ge (v "batch") (.int 1)]
  updates :=
    [ ("kvWriteEpoch", QntExpr.add (v "kvWriteEpoch") (.int 1)),
      ("boundsWriteEpoch", v "effBoundsW"),
      ("boundsCompactionEpoch", v "effBoundsC"),
      ("kvLen", QntExpr.add (v "kvLen") (v "batch")),
      ("actuatorRewriteWaves",
        QntExpr.ite (v "admitted") (QntExpr.add (v "actuatorRewriteWaves") (.int 1)) (v "actuatorRewriteWaves")),
      ("actuatorBypassWaves",
        QntExpr.ite (v "admitted") (v "actuatorBypassWaves") (QntExpr.add (v "actuatorBypassWaves") (.int 1))) ]

def actRollback : QntAction where
  name := "stepActuatorSetPosRollback"
  params := [{ name := "targetPos", ty := .int, fixedArg := some (.int 64) }]
  guards := [QntExpr.ge (v "targetPos") (.int 1), QntExpr.le (v "targetPos") (v "kvLen")]
  updates :=
    [ ("kvWriteEpoch", QntExpr.add (v "kvWriteEpoch") (.int 1)),
      ("kvCompactionEpoch", QntExpr.add (v "kvCompactionEpoch") (.int 1)),
      ("kvLen", v "targetPos"),
      ("actuatorRollbacks", QntExpr.add (v "actuatorRollbacks") (.int 1)) ]

def actRegisterPeers : QntAction where
  name := "stepUnifiedRegisterPeers"
  params :=
    [ { name := "tenantDomain", ty := .int, domain := .setLit [.int 0, .int 1] },
      { name := "quarantined", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "addCount", ty := .int, domain := .setLit [.int 0, .int 2, .int 20] },
      { name := "validEndpoints", ty := .bool, domain := .setLit [.bool true, .bool false] } ]
  lets :=
    [ ("authFail", QntExpr.or (QntExpr.le (v "tenantDomain") (.int 0)) (v "quarantined")),
      ("reqFail", QntExpr.and (QntExpr.not (v "authFail"))
        (.disj
          [ QntExpr.le (v "addCount") (.int 0),
            QntExpr.not (v "validEndpoints"),
            QntExpr.gt (QntExpr.add (v "registeredPeers") (v "addCount")) (v "maxPeers") ])),
      ("admitted", QntExpr.and (QntExpr.not (v "authFail")) (QntExpr.not (v "reqFail"))) ]
  updates :=
    [ ("registeredPeers",
        QntExpr.ite (v "admitted") (QntExpr.add (v "registeredPeers") (v "addCount")) (v "registeredPeers")),
      ("unifiedRejected403",
        QntExpr.ite (v "authFail") (QntExpr.add (v "unifiedRejected403") (.int 1)) (v "unifiedRejected403")),
      ("unifiedRejected400",
        QntExpr.ite (v "reqFail") (QntExpr.add (v "unifiedRejected400") (.int 1)) (v "unifiedRejected400")) ]

def actTriggerTick : QntAction where
  name := "stepUnifiedTriggerTick"
  params :=
    [ { name := "tenantDomain", ty := .int, domain := .setLit [.int 0, .int 1] },
      { name := "quarantined", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "peerHealthy", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "baseBo", ty := .int, fixedArg := some (.int 250) } ]
  lets :=
    [ ("authFail", QntExpr.or (QntExpr.le (v "tenantDomain") (.int 0)) (v "quarantined")),
      ("nextFails",
        QntExpr.ite (v "authFail") (v "peerConsecFailures")
          (QntExpr.ite (v "peerHealthy") (.int 0) (QntExpr.add (v "peerConsecFailures") (.int 1)))),
      ("rawBo",
        QntExpr.ite (v "authFail") (v "peerBackoffMs")
          (QntExpr.ite (v "peerHealthy") (.int 0)
            (QntExpr.ite (QntExpr.eq (v "peerConsecFailures") (.int 0))
              (v "baseBo") (QntExpr.mul (v "peerBackoffMs") (.int 2))))),
      ("nextBo",
        QntExpr.ite (QntExpr.gt (v "rawBo") (v "peerMaxBackoffMs")) (v "peerMaxBackoffMs") (v "rawBo")),
      ("healed", .conj [QntExpr.not (v "authFail"), v "peerHealthy", QntExpr.gt (v "peerConsecFailures") (.int 0)]) ]
  guards := [QntExpr.ge (v "baseBo") (.int 50), QntExpr.le (v "baseBo") (v "peerMaxBackoffMs")]
  updates :=
    [ ("peerConsecFailures", v "nextFails"),
      ("peerBackoffMs", v "nextBo"),
      ("unifiedTicksRun",
        QntExpr.ite (v "authFail") (v "unifiedTicksRun") (QntExpr.add (v "unifiedTicksRun") (.int 1))),
      ("unifiedSelfHeals",
        QntExpr.ite (v "healed") (QntExpr.add (v "unifiedSelfHeals") (.int 1)) (v "unifiedSelfHeals")),
      ("unifiedRejected403",
        QntExpr.ite (v "authFail") (QntExpr.add (v "unifiedRejected403") (.int 1)) (v "unifiedRejected403")) ]

def actInjectUnchecked : QntAction where
  name := "injectUncheckedMutant"
  params :=
    [ { name := "newActiveRewriter", ty := .int },
      { name := "newRewriterInstalled", ty := .bool },
      { name := "newRegPeers", ty := .int },
      { name := "newPoisoned", ty := .int },
      { name := "batchEpochViol", ty := .int },
      { name := "rewriterLeakViol", ty := .int },
      { name := "firewallViol", ty := .int },
      { name := "capOrPoisonViol", ty := .int } ]
  updates :=
    [ ("hookEnabled", .bool false),
      ("rewriterInstalled", v "newRewriterInstalled"),
      ("activeRewriterId", v "newActiveRewriter"),
      ("registeredPeers", v "newRegPeers"),
      ("unifiedPoisoned", v "newPoisoned"),
      ("actuatorBatchOrEpochViolations", v "batchEpochViol"),
      ("actuatorRewriterLeakViolations", v "rewriterLeakViol"),
      ("unifiedFirewallViolations", v "firewallViol"),
      ("unifiedPeerCapOrPoisonViolations", v "capOrPoisonViol") ]
  includeInStep := false

def baseInvariants : List QntInv :=
  [ { name := "invActuatorBatchAndEpochSafe",
      expr := .conj
        [ QntExpr.le (v "boundsWriteEpoch") (v "kvWriteEpoch"),
          QntExpr.le (v "boundsCompactionEpoch") (v "kvCompactionEpoch"),
          QntExpr.eq (v "actuatorBatchOrEpochViolations") (.int 0) ] },
    { name := "invActuatorRewriterRestored",
      expr := QntExpr.and
        (QntExpr.implies (QntExpr.not (v "hookEnabled"))
          (QntExpr.and (QntExpr.not (v "rewriterInstalled"))
            (QntExpr.eq (v "activeRewriterId") (v "prevRewriterId"))))
        (QntExpr.eq (v "actuatorRewriterLeakViolations") (.int 0)) },
    { name := "invUnifiedFirewallSafe",
      expr := QntExpr.eq (v "unifiedFirewallViolations") (.int 0) },
    { name := "invUnifiedPeerCapAndZeroPoison",
      expr := .conj
        [ QntExpr.ge (v "registeredPeers") (.int 0),
          QntExpr.le (v "registeredPeers") (v "maxPeers"),
          QntExpr.ge (v "peerBackoffMs") (.int 0),
          QntExpr.le (v "peerBackoffMs") (v "peerMaxBackoffMs"),
          QntExpr.eq (v "unifiedPoisoned") (.int 0),
          QntExpr.eq (v "unifiedPeerCapOrPoisonViolations") (.int 0) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addVars baseVars,
      QntSpec.addActions
        [ actAttach, actDisableUnwind, actWave, actRollback,
          actRegisterPeers, actTriggerTick, actInjectUnchecked ],
      QntSpec.addInvariants baseInvariants ]
    (QntSpec.empty "actuator_unified_plane")

/-! ## 4 Oracle-Preserving Red-Team Delta Mutants -/

def mutantLeakRewriter : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_actuator_leaks_rewriter_on_disable"
    [ QntSpec.dropActionUpdate "stepDisableOrUnwindSuper32Hook" "activeRewriterId" ]

def mutantPeerCapOverflow : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_unified_peer_cap_overflow"
    [ QntSpec.replaceActionUpdate "stepUnifiedRegisterPeers" "registeredPeers"
        (QntExpr.add (v "registeredPeers") (v "addCount")) ]

def mutantUnboundedBackoff : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_unified_unbounded_backoff"
    [ QntSpec.overrideAction "stepUnifiedTriggerTick" fun a =>
        { a with
          params :=
            [ { name := "tenantDomain", ty := .int, fixedArg := some (.int 1) },
              { name := "quarantined", ty := .bool, fixedArg := some (.bool false) },
              { name := "peerHealthy", ty := .bool, fixedArg := some (.bool false) },
              { name := "baseBo", ty := .int, fixedArg := some (.int 16000) } ],
          guards := [QntExpr.ge (v "baseBo") (.int 50)],
          updates := a.updates.map fun (k, rhs) =>
            if k == "peerBackoffMs" then (k, v "rawBo") else (k, rhs) } ]

def mutantStaleBoundsEpochAdvance : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_actuator_bounds_ahead_of_kv"
    [ QntSpec.replaceActionUpdate "stepAttachSuper32Hook" "boundsWriteEpoch"
        (QntExpr.add (v "kvWriteEpoch") (.int 1)) ]

theorem mutantLeakRewriter_preserves_oracle :
    mutantLeakRewriter.vars = positiveSpec.vars ∧ mutantLeakRewriter.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.dropActionUpdate_oraclePreserving _ _

theorem mutantPeerCapOverflow_preserves_oracle :
    mutantPeerCapOverflow.vars = positiveSpec.vars ∧ mutantPeerCapOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantUnboundedBackoff_preserves_oracle :
    mutantUnboundedBackoff.vars = positiveSpec.vars ∧ mutantUnboundedBackoff.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantStaleBoundsEpochAdvance_preserves_oracle :
    mutantStaleBoundsEpochAdvance.vars = positiveSpec.vars ∧
    mutantStaleBoundsEpochAdvance.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

def mainArtifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/actuator_unified_plane.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ActuatorUnifiedPlaneSpec.lean`.\n" ++
    "// Decode-Actuator Super32 Hook & Unified Serving-Plane Anti-Entropy State Machine."
  positive := positiveSpec
  mutants :=
    [ mutantLeakRewriter,
      mutantPeerCapOverflow,
      mutantUnboundedBackoff,
      mutantStaleBoundsEpochAdvance ]
  deltaBase := some "actuator_unified_plane_base"

def adversarialRuns : List QntRun :=
  [ { name := "positiveActuatorPrefillDecodeSpecRollbackUnwindTest",
      steps :=
        [ .call "stepAttachSuper32Hook" [],
          .call "stepActuatorWave" [.int 8, .bool true, .bool false],
          .call "stepActuatorWave" [.int 1, .bool true, .bool false],
          .call "stepActuatorWave" [.int 4, .bool true, .bool false],
          .call "stepActuatorSetPosRollback" [.int 128],
          .call "stepActuatorWave" [.int 1, .bool false, .bool false],
          .call "stepActuatorWave" [.int 1, .bool true, .bool false],
          .call "stepDisableOrUnwindSuper32Hook" [],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "actuatorRewriteWaves") (.int 2),
              QntExpr.eq (v "actuatorBypassWaves") (.int 3),
              QntExpr.eq (v "actuatorRollbacks") (.int 1),
              QntExpr.not (v "rewriterInstalled"),
              QntExpr.eq (v "activeRewriterId") (v "prevRewriterId") ]) ] },
    { name := "positiveActuatorSwaWrapFallbackWhileGlobalContinuesTest",
      steps :=
        [ .call "stepAttachSuper32Hook" [],
          .call "stepActuatorWave" [.int 400, .bool true, .bool true],
          .call "stepActuatorWave" [.int 1, .bool true, .bool true],
          .call "stepActuatorWave" [.int 1, .bool true, .bool false],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "actuatorRewriteWaves") (.int 1),
              QntExpr.eq (v "actuatorBypassWaves") (.int 2) ]) ] },
    { name := "positiveUnifiedPlaneFirewallAndCapEnforcementTest",
      steps :=
        [ .call "stepUnifiedRegisterPeers" [.int 0, .bool false, .int 2, .bool true],
          .call "stepUnifiedRegisterPeers" [.int 1, .bool true, .int 2, .bool true],
          .call "stepUnifiedTriggerTick" [.int 1, .bool true, .bool true, .int 250],
          .call "stepUnifiedRegisterPeers" [.int 1, .bool false, .int 20, .bool true],
          .call "stepUnifiedRegisterPeers" [.int 1, .bool false, .int 3, .bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "registeredPeers") (.int 3),
              QntExpr.eq (v "unifiedRejected403") (.int 3),
              QntExpr.eq (v "unifiedRejected400") (.int 1),
              QntExpr.eq (v "unifiedTicksRun") (.int 0) ]) ] },
    { name := "positiveUnifiedPlaneAdaptiveBackoffAndSelfHealTest",
      steps :=
        [ .call "stepUnifiedRegisterPeers" [.int 1, .bool false, .int 3, .bool true],
          .call "stepUnifiedTriggerTick" [.int 1, .bool false, .bool false, .int 250],
          .call "stepUnifiedTriggerTick" [.int 1, .bool false, .bool false, .int 250],
          .call "stepUnifiedTriggerTick" [.int 1, .bool false, .bool true, .int 250],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "unifiedTicksRun") (.int 3),
              QntExpr.eq (v "peerConsecFailures") (.int 0),
              QntExpr.eq (v "peerBackoffMs") (.int 0),
              QntExpr.eq (v "unifiedSelfHeals") (.int 1),
              QntExpr.eq (v "unifiedPoisoned") (.int 0) ]) ] },
    { name := "neg15ActuatorBypassedBatchOrEpochGuardCaughtTest",
      steps :=
        [ .call "injectUncheckedMutant" [.int 10, .bool false, .int 0, .int 0, .int 1, .int 0, .int 0, .int 0],
          .expect (QntExpr.and (QntExpr.not (v "invActuatorBatchAndEpochSafe")) (QntExpr.not (v "invAll"))) ] },
    { name := "neg16ActuatorLeakedRewriterOnDisableOrErrorCaughtTest",
      steps :=
        [ .call "injectUncheckedMutant" [.int 99, .bool true, .int 0, .int 0, .int 0, .int 1, .int 0, .int 0],
          .expect (QntExpr.and (QntExpr.not (v "invActuatorRewriterRestored")) (QntExpr.not (v "invAll"))) ] },
    { name := "neg17QuarantinedTenantMutatedPeerRingOrTickCaughtTest",
      steps :=
        [ .call "injectUncheckedMutant" [.int 10, .bool false, .int 2, .int 0, .int 0, .int 0, .int 1, .int 0],
          .expect (QntExpr.and (QntExpr.not (v "invUnifiedFirewallSafe")) (QntExpr.not (v "invAll"))) ] },
    { name := "neg18UnifiedPlaneExceededPeerCapOrAdmittedPoisonCaughtTest",
      steps :=
        [ .call "injectUncheckedMutant" [.int 10, .bool false, .int 24, .int 1, .int 0, .int 0, .int 0, .int 1],
          .expect (QntExpr.and (QntExpr.not (v "invUnifiedPeerCapAndZeroPoison")) (QntExpr.not (v "invAll"))) ] } ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind (.extension (positiveSpec.vars.map QntVar.name)),
      QntSpec.addImports [{ spec := "import actuator_unified_plane.* from \"./actuator_unified_plane\"" }],
      QntSpec.addRuns adversarialRuns ]
    (QntSpec.empty "actuator_unified_plane_adversarial")

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/actuator_unified_plane_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ActuatorUnifiedPlaneSpec.lean`.\n" ++
    "// Red-Blue Adversarial Suite for Decode-Actuator Super32 Hook & Unified Serving Plane."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ActuatorUnifiedPlane
