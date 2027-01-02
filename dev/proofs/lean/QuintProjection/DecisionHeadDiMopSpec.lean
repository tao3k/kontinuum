import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for:
- Full 5-subsystem `reasoning/` closure below `{runtime, server}`,
- Dual-slice `DecisionHeadGdnPoolCap.` + `DecisionHeadDeviceProgramCap.` MOP gating,
- `AscentEffectDispatcherCap.` passthrough-default & unregister hygiene,
- `ProcessMajfltProbeCap.` wait-free cross-actor visibility.

Auto-frames all 11 state variables and derives 6 kernel-checked
oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.DecisionHeadDiMop

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def baseVars : List QntVar :=
  [ { name := "dhImportsRuntimeGdnPool", ty := .int, init := .int 0 },
    { name := "dhBackendImportsRuntimeDeviceProg", ty := .int, init := .int 0 },
    { name := "devProgRegistered", ty := .bool, init := .bool false },
    { name := "devProgContractValid", ty := .bool, init := .bool true },
    { name := "devProgUnregPredReturnsTrue", ty := .bool, init := .bool false },
    { name := "devProgScopedDepth", ty := .int, init := .int 0 },
    { name := "devProgScopedLeaked", ty := .bool, init := .bool false },
    { name := "effectRegistered", ty := .bool, init := .bool false },
    { name := "effectStaleAfterUnregister", ty := .bool, init := .bool false },
    { name := "majfltGlobalRegistered", ty := .bool, init := .bool false },
    { name := "majfltActorBVisible", ty := .bool, init := .bool false } ]

def baseActions : List QntAction :=
  [ { name := "registerValidDevProg",
      updates := [("devProgRegistered", .bool true), ("devProgContractValid", .bool true)] },
    { name := "rejectMalformedDevProg",
      updates := [] },
    { name := "evalUnregPredFailClosed",
      guards := [QntExpr.not (v "devProgRegistered")],
      updates := [("devProgUnregPredReturnsTrue", .bool false)] },
    { name := "scopedDevProgEnterExit",
      updates := [("devProgScopedDepth", .int 0), ("devProgScopedLeaked", .bool false)] },
    { name := "registerEffectDispatcher",
      updates := [("effectRegistered", .bool true), ("effectStaleAfterUnregister", .bool false)] },
    { name := "unregisterEffectDispatcherClean",
      updates := [("effectRegistered", .bool false), ("effectStaleAfterUnregister", .bool false)] },
    { name := "registerMajfltWaitFree",
      updates := [("majfltGlobalRegistered", .bool true), ("majfltActorBVisible", .bool true)] } ]

def baseInvariants : List QntInv :=
  [ { name := "invFullReasoningClosure",
      expr := QntExpr.and (QntExpr.eq (v "dhImportsRuntimeGdnPool") (.int 0))
        (QntExpr.eq (v "dhBackendImportsRuntimeDeviceProg") (.int 0)) },
    { name := "invDevProgContractSound",
      expr := .conj
        [ QntExpr.or (QntExpr.not (v "devProgRegistered")) (v "devProgContractValid"),
          QntExpr.not (v "devProgUnregPredReturnsTrue"),
          QntExpr.not (v "devProgScopedLeaked") ] },
    { name := "invEffectUnregisterClean",
      expr := QntExpr.not (v "effectStaleAfterUnregister") },
    { name := "invMajfltCrossActorVisible",
      expr := QntExpr.or (QntExpr.not (v "majfltGlobalRegistered")) (v "majfltActorBVisible") } ]

def positiveRuns : List QntRun :=
  [ { name := "happyPathTest",
      steps :=
        [ .call "evalUnregPredFailClosed" [],
          .call "rejectMalformedDevProg" [],
          .call "registerValidDevProg" [],
          .call "scopedDevProgEnterExit" [],
          .call "registerEffectDispatcher" [],
          .call "unregisterEffectDispatcherClean" [],
          .call "registerMajfltWaitFree" [],
          .expect (v "invAll") ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addVars baseVars,
      QntSpec.addActions baseActions,
      QntSpec.addInvariants baseInvariants,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "decision_head_di_mop_positive")

def mutantImportsGdnPool : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_decision_head_imports_runtime_gdn_pool"
    [ QntSpec.injectAction
        { name := "bugImportsGdnPool", updates := [("dhImportsRuntimeGdnPool", .int 1)] } ]

def mutantImportsDeviceProg : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_decision_head_backend_imports_runtime_device_program"
    [ QntSpec.injectAction
        { name := "bugImportsDeviceProg", updates := [("dhBackendImportsRuntimeDeviceProg", .int 1)] } ]

def mutantMalformedDevProg : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_malformed_dh_device_prog_bypasses_mop_contract"
    [ QntSpec.overrideAction "rejectMalformedDevProg" fun a =>
        { a with updates := [("devProgRegistered", .bool true), ("devProgContractValid", .bool false)] } ]

def mutantUnregPredFailsOpen : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_unregistered_dh_gpu_predicate_fails_open"
    [ QntSpec.replaceActionUpdate "evalUnregPredFailClosed" "devProgUnregPredReturnsTrue" (.bool true) ]

def mutantEffectStaleHandler : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_ascent_effect_unregister_leaves_stale_handler"
    [ QntSpec.replaceActionUpdate "unregisterEffectDispatcherClean" "effectStaleAfterUnregister" (.bool true) ]

def mutantMajfltThreadLocalDrift : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_majflt_probe_thread_local_drift_hides_registration"
    [ QntSpec.replaceActionUpdate "registerMajfltWaitFree" "majfltActorBVisible" (.bool false) ]

theorem mutantImportsGdnPool_preserves_oracle :
    mutantImportsGdnPool.vars = positiveSpec.vars ∧ mutantImportsGdnPool.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

theorem mutantImportsDeviceProg_preserves_oracle :
    mutantImportsDeviceProg.vars = positiveSpec.vars ∧ mutantImportsDeviceProg.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

theorem mutantMalformedDevProg_preserves_oracle :
    mutantMalformedDevProg.vars = positiveSpec.vars ∧ mutantMalformedDevProg.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantUnregPredFailsOpen_preserves_oracle :
    mutantUnregPredFailsOpen.vars = positiveSpec.vars ∧ mutantUnregPredFailsOpen.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantEffectStaleHandler_preserves_oracle :
    mutantEffectStaleHandler.vars = positiveSpec.vars ∧ mutantEffectStaleHandler.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantMajfltThreadLocalDrift_preserves_oracle :
    mutantMajfltThreadLocalDrift.vars = positiveSpec.vars ∧ mutantMajfltThreadLocalDrift.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/decision_head_closure_and_di_mop_negative_mutants.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/DecisionHeadDiMopSpec.lean`.\n" ++
    "// Positive Model & 6 Oracle-Preserving Negative Mutants for Decision-Head DI-MOP Closure."
  positive := positiveSpec
  mutants :=
    [ mutantImportsGdnPool,
      mutantImportsDeviceProg,
      mutantMalformedDevProg,
      mutantUnregPredFailsOpen,
      mutantEffectStaleHandler,
      mutantMajfltThreadLocalDrift ]
  deltaBase := some "decision_head_di_mop_core"

end Kontinuum.QuintProjection.DecisionHeadDiMop
