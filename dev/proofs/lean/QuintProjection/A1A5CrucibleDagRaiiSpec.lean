import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for Audit Closures A1
(Blind GPU Crucible Capability DAG + Scoped RAII Buffer Reclamation) and A5
(Opt-In DecodeEngine Feature Mounting), with 4 kernel-checked oracle-preserving
red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.A1A5CrucibleDagRaii

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def baseConsts : List QntConst :=
  [ { name := "TIER_STD", value := .int 0 },
    { name := "TIER_KERNEL", value := .int 1 },
    { name := "TIER_RUNTIME", value := .int 2 },
    { name := "TIER_SERVER", value := .int 3 } ]

def basePureDefs : List QntPureDef :=
  [ { name := "strictlyDownward",
      params := [("srcTier", .int), ("dstTier", .int)],
      retTy := .bool,
      body := QntExpr.lt (v "dstTier") (v "srcTier") } ]

def baseVars : List QntVar :=
  [ { name := "kernelUsesRuntimeEdge", ty := .bool, init := .bool false },
    { name := "capRegistered", ty := .bool, init := .bool false },
    { name := "liveBufs", ty := .int, init := .int 0 },
    { name := "leakedBufs", ty := .int, init := .int 0 },
    { name := "scopeDepth", ty := .int, init := .int 0 },
    { name := "scopeAllocs", ty := .int, init := .int 0 },
    { name := "featureMounted", ty := .bool, init := .bool true },
    { name := "optInEnabled", ty := .bool, init := .bool false },
    { name := "baselineMutatedWhenDisabled", ty := .bool, init := .bool false } ]

def baseActions : List QntAction :=
  [ { name := "registerCap",
      updates := [("capRegistered", .bool true)] },
    { name := "unregisterCap",
      guards := [QntExpr.eq (v "scopeDepth") (.int 0), QntExpr.eq (v "liveBufs") (.int 0)],
      updates := [("capRegistered", .bool false)] },
    { name := "enterCrucibleScope",
      guards := [QntExpr.eq (v "scopeDepth") (.int 0)],
      updates := [("scopeDepth", .int 1), ("scopeAllocs", .int 0)] },
    { name := "allocInScope",
      guards :=
        [ QntExpr.eq (v "scopeDepth") (.int 1),
          v "capRegistered",
          QntExpr.lt (v "scopeAllocs") (.int 8) ],
      updates :=
        [ ("liveBufs", QntExpr.add (v "liveBufs") (.int 1)),
          ("scopeAllocs", QntExpr.add (v "scopeAllocs") (.int 1)) ] },
    { name := "failClosedAllocUnregistered",
      guards := [QntExpr.not (v "capRegistered")],
      updates := [] },
    { name := "exitCrucibleScopeUnwindProtect",
      guards := [QntExpr.eq (v "scopeDepth") (.int 1)],
      updates :=
        [ ("scopeDepth", .int 0),
          ("liveBufs", QntExpr.sub (v "liveBufs") (v "scopeAllocs")),
          ("scopeAllocs", .int 0) ] },
    { name := "toggleOptIn",
      params := [{ name := "enable", ty := .bool, domain := .setLit [.bool true, .bool false] }],
      guards := [v "featureMounted"],
      updates := [("optInEnabled", v "enable")] } ]

def baseInvariants : List QntInv :=
  [ { name := "invDagAcyclic",
      expr := .conj
        [ QntExpr.not (v "kernelUsesRuntimeEdge"),
          .call "strictlyDownward" [v "TIER_KERNEL", v "TIER_STD"],
          .call "strictlyDownward" [v "TIER_RUNTIME", v "TIER_STD"],
          QntExpr.not (.call "strictlyDownward" [v "TIER_KERNEL", v "TIER_RUNTIME"]) ] },
    { name := "invZeroBufferLeak",
      expr := .conj
        [ QntExpr.eq (v "leakedBufs") (.int 0),
          QntExpr.ge (v "liveBufs") (.int 0),
          QntExpr.ite (QntExpr.eq (v "scopeDepth") (.int 0))
            (QntExpr.eq (v "liveBufs") (.int 0))
            (QntExpr.eq (v "liveBufs") (v "scopeAllocs")) ] },
    { name := "invUnregisteredFailClosed",
      expr := QntExpr.ite (QntExpr.not (v "capRegistered")) (QntExpr.eq (v "liveBufs") (.int 0)) (.bool true) },
    { name := "invDecodeBaselineIsolation",
      expr := QntExpr.not (v "baselineMutatedWhenDisabled") } ]

def positiveRuns : List QntRun :=
  [ { name := "positiveLifecycleTest",
      steps :=
        [ .call "failClosedAllocUnregistered" [],
          .call "registerCap" [],
          .call "enterCrucibleScope" [],
          .call "allocInScope" [],
          .call "allocInScope" [],
          .call "exitCrucibleScopeUnwindProtect" [],
          .call "toggleOptIn" [.bool true],
          .call "toggleOptIn" [.bool false],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "liveBufs") (.int 0),
              QntExpr.not (v "optInEnabled") ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addConsts baseConsts,
      QntSpec.addPureDefs basePureDefs,
      QntSpec.addVars baseVars,
      QntSpec.addActions baseActions,
      QntSpec.addInvariants baseInvariants,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "a1_a5_positive")

def mutantKernelImportsRuntime : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_kernel_imports_runtime_breaks_dag"
    [ QntSpec.injectAction
        { name := "bugKernelImportsRuntime",
          updates := [("kernelUsesRuntimeEdge", .bool true)] } ]

def mutantExceptionLeaksBufs : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_crucible_exception_skips_buffer_reclaim_leaks"
    [ QntSpec.overrideAction "exitCrucibleScopeUnwindProtect" fun a =>
        { a with
          guards := [QntExpr.eq (v "scopeDepth") (.int 1), QntExpr.gt (v "scopeAllocs") (.int 0)],
          updates :=
            [ ("scopeDepth", .int 0),
              ("leakedBufs", QntExpr.add (v "leakedBufs") (v "scopeAllocs")),
              ("scopeAllocs", .int 0) ] } ]

def mutantUnregisteredAlloc : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_unregistered_cap_allocates_phantom_buf"
    [ QntSpec.overrideAction "failClosedAllocUnregistered" fun a =>
        { a with
          updates :=
            [ ("liveBufs", QntExpr.add (v "liveBufs") (.int 1)),
              ("scopeAllocs", QntExpr.add (v "scopeAllocs") (.int 1)) ] } ]

def mutantDisabledMutatesBaseline : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_opt_in_disabled_mutates_baseline_decode_output"
    [ QntSpec.injectAction
        { name := "bugDisabledMutatesBaseline",
          guards := [v "featureMounted", QntExpr.not (v "optInEnabled")],
          updates := [("baselineMutatedWhenDisabled", .bool true)] } ]

theorem mutantKernelImportsRuntime_preserves_oracle :
    mutantKernelImportsRuntime.vars = positiveSpec.vars ∧
    mutantKernelImportsRuntime.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

theorem mutantExceptionLeaksBufs_preserves_oracle :
    mutantExceptionLeaksBufs.vars = positiveSpec.vars ∧
    mutantExceptionLeaksBufs.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantUnregisteredAlloc_preserves_oracle :
    mutantUnregisteredAlloc.vars = positiveSpec.vars ∧
    mutantUnregisteredAlloc.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantDisabledMutatesBaseline_preserves_oracle :
    mutantDisabledMutatesBaseline.vars = positiveSpec.vars ∧
    mutantDisabledMutatesBaseline.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/a1_a5_crucible_dag_raii_decode_mount_negative_mutants.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/A1A5CrucibleDagRaiiSpec.lean`.\n" ++
    "// Audit Closures A1 (Blind GPU Crucible DAG + Scoped RAII) and A5 (Opt-In DecodeEngine)."
  positive := positiveSpec
  mutants :=
    [ mutantKernelImportsRuntime,
      mutantExceptionLeaksBufs,
      mutantUnregisteredAlloc,
      mutantDisabledMutatesBaseline ]
  deltaBase := some "a1_a5_core"

end Kontinuum.QuintProjection.A1A5CrucibleDagRaii
