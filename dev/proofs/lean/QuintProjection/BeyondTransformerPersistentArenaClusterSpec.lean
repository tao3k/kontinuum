import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Persistent Zero-Allocation
Speculative Tree Arena (`stree-session-arena`) & Stateful Lock-Free `Server.HttpPlane`
`JEPA-WEAVE` Cluster Session Registry (`BeyondTransformerPersistentArenaClusterSpec.lean`):
  1. `persistentSpecTreeArenaMixin`:
     - `warmTurnSpawns == 0`, `warmTurnScratchReallocs == 0`,
     - `persistentPoolSpawns <= ephemeralPoolSpawns` (strictly `<` after warm turn),
     - `zombieHelpers == 0`, `zeroUlpViolations == 0`, `leakedCowSeqs == 0`.
  2. `statefulClusterSessionMixin`:
     - `sessionDredEpoch >= retractedEpochFloor`,
     - `forgottenRevocations == 0`, `staleWorkerRoutes == 0`,
     - `zeroGpuPressureWakes == 0`, `recertPendingMask == 1`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerPersistentArenaCluster

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Persistent Zero-Alloc Speculative Tree Session Arena -/

def persistentSpecTreeArenaMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "sessionTurns", ty := .int, init := .int 0 },
          { name := "warmTurns", ty := .int, init := .int 0 },
          { name := "persistentPoolSpawns", ty := .int, init := .int 3 },
          { name := "ephemeralPoolSpawns", ty := .int, init := .int 3 },
          { name := "warmTurnSpawns", ty := .int, init := .int 0 },
          { name := "warmTurnScratchReallocs", ty := .int, init := .int 0 },
          { name := "zombieHelpers", ty := .int, init := .int 0 },
          { name := "zeroUlpViolations", ty := .int, init := .int 0 },
          { name := "leakedCowSeqs", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepPersistentArenaTurn",
            params := [{ name := "deepModel", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "sessionTurns") (.int 128)],
            updates :=
              [ ("sessionTurns", QntExpr.add (v "sessionTurns") (.int 1)),
                ("warmTurns",
                  QntExpr.ite (QntExpr.ge (v "sessionTurns") (.int 1))
                    (QntExpr.add (v "warmTurns") (.int 1))
                    (v "warmTurns")),
                ("persistentPoolSpawns", .int 3),
                ("ephemeralPoolSpawns",
                  QntExpr.add (v "ephemeralPoolSpawns") (.int 3)),
                ("warmTurnSpawns", .int 0),
                ("warmTurnScratchReallocs", .int 0),
                ("zombieHelpers", .int 0),
                ("zeroUlpViolations", .int 0),
                ("leakedCowSeqs", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invPersistentArenaZeroChurn",
            expr := .conj
              [ QntExpr.le (v "persistentPoolSpawns") (v "ephemeralPoolSpawns"),
                QntExpr.eq (v "warmTurnSpawns") (.int 0),
                QntExpr.eq (v "warmTurnScratchReallocs") (.int 0),
                QntExpr.eq (v "zombieHelpers") (.int 0),
                QntExpr.eq (v "zeroUlpViolations") (.int 0),
                QntExpr.eq (v "leakedCowSeqs") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Stateful Lock-Free HTTP JEPA-WEAVE Cluster Session Registry -/

def statefulClusterSessionMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "sessionDredEpoch", ty := .int, init := .int 1 },
          { name := "retractedEpochFloor", ty := .int, init := .int 1 },
          { name := "persistedLandmarks", ty := .int, init := .int 0 },
          { name := "forgottenRevocations", ty := .int, init := .int 0 },
          { name := "staleWorkerRoutes", ty := .int, init := .int 0 },
          { name := "zeroGpuPressureWakes", ty := .int, init := .int 0 },
          { name := "recertPendingMask", ty := .int, init := .int 1 },
          { name := "httpClusterTurns", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepStatefulHttpPromoteAndServe",
            params := [{ name := "zeroGpuHit", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "httpClusterTurns") (.int 128)],
            updates :=
              [ ("persistedLandmarks",
                  QntExpr.ite (QntExpr.lt (v "persistedLandmarks") (.int 32))
                    (QntExpr.add (v "persistedLandmarks") (.int 1))
                    (v "persistedLandmarks")),
                ("forgottenRevocations", .int 0),
                ("staleWorkerRoutes", .int 0),
                ("zeroGpuPressureWakes", .int 0),
                ("httpClusterTurns", QntExpr.add (v "httpClusterTurns") (.int 1)) ] },
          { name := "stepStatefulHttpDredRetract",
            params := [],
            guards := [QntExpr.lt (v "sessionDredEpoch") (.int 64)],
            updates :=
              [ ("sessionDredEpoch", QntExpr.add (v "sessionDredEpoch") (.int 1)),
                ("retractedEpochFloor", QntExpr.add (v "sessionDredEpoch") (.int 1)),
                ("persistedLandmarks", .int 0),
                ("forgottenRevocations", .int 0),
                ("staleWorkerRoutes", .int 0),
                ("recertPendingMask", .int 1) ] } ],
      QntSpec.addInvariants
        [ { name := "invStatefulClusterSessionSafety",
            expr := .conj
              [ QntExpr.ge (v "sessionDredEpoch") (v "retractedEpochFloor"),
                QntExpr.eq (v "forgottenRevocations") (.int 0),
                QntExpr.eq (v "staleWorkerRoutes") (.int 0),
                QntExpr.eq (v "zeroGpuPressureWakes") (.int 0),
                QntExpr.eq (v "recertPendingMask") (.int 1) ] } ] ]

/-! ## 3. Positive Runs, Stacked Spec & 6 Oracle-Preserving Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "positivePersistentArenaAndStatefulClusterTest",
      steps :=
        [ .call "init" [],
          .call "stepPersistentArenaTurn" [.bool false],
          .call "stepPersistentArenaTurn" [.bool true],
          .call "stepStatefulHttpPromoteAndServe" [.bool false],
          .call "stepStatefulHttpPromoteAndServe" [.bool true],
          .call "stepStatefulHttpDredRetract" [],
          .call "stepStatefulHttpPromoteAndServe" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "sessionTurns") (.int 2),
              QntExpr.eq (v "warmTurns") (.int 1),
              QntExpr.lt (v "persistentPoolSpawns") (v "ephemeralPoolSpawns"),
              QntExpr.eq (v "warmTurnSpawns") (.int 0),
              QntExpr.eq (v "warmTurnScratchReallocs") (.int 0),
              QntExpr.eq (v "zombieHelpers") (.int 0),
              QntExpr.eq (v "zeroUlpViolations") (.int 0),
              QntExpr.eq (v "sessionDredEpoch") (.int 2),
              QntExpr.eq (v "forgottenRevocations") (.int 0),
              QntExpr.eq (v "staleWorkerRoutes") (.int 0),
              QntExpr.eq (v "persistedLandmarks") (.int 1) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ persistentSpecTreeArenaMixin,
      statefulClusterSessionMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_persistent_arena_cluster_positive")

def mut1WarmSpawnRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_warm_spawn_regression"
    (QntSpec.replaceActionUpdate "stepPersistentArenaTurn"
      "warmTurnSpawns" (.int 3))

def mut2WarmScratchReallocChurn : QntSpec :=
  mkOracleMutant positiveSpec "neg_warm_scratch_realloc_churn"
    (QntSpec.replaceActionUpdate "stepPersistentArenaTurn"
      "warmTurnScratchReallocs" (.int 48))

def mut3ArenaScratchAliasing0Ulp : QntSpec :=
  mkOracleMutant positiveSpec "neg_arena_scratch_aliasing_0ulp"
    (QntSpec.replaceActionUpdate "stepPersistentArenaTurn"
      "zeroUlpViolations" (.int 1))

def mut4StatelessFenceForgotRevocation : QntSpec :=
  mkOracleMutant positiveSpec "neg_stateless_fence_forgot_revocation"
    (QntSpec.replaceActionUpdate "stepStatefulHttpPromoteAndServe"
      "forgottenRevocations" (.int 1))

def mut5StaleEpochWorkerAdmitted : QntSpec :=
  mkOracleMutant positiveSpec "neg_stale_epoch_worker_admitted"
    (QntSpec.replaceActionUpdate "stepStatefulHttpDredRetract"
      "staleWorkerRoutes" (.int 1))

def mut6ZeroGpuPressureWokeGpu : QntSpec :=
  mkOracleMutant positiveSpec "neg_zero_gpu_pressure_woke_gpu"
    (QntSpec.replaceActionUpdate "stepStatefulHttpPromoteAndServe"
      "zeroGpuPressureWakes" (.int 1))

theorem mut1WarmSpawnRegression_preserves_oracle :
    mut1WarmSpawnRegression.vars = positiveSpec.vars ∧
    mut1WarmSpawnRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2WarmScratchReallocChurn_preserves_oracle :
    mut2WarmScratchReallocChurn.vars = positiveSpec.vars ∧
    mut2WarmScratchReallocChurn.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3ArenaScratchAliasing0Ulp_preserves_oracle :
    mut3ArenaScratchAliasing0Ulp.vars = positiveSpec.vars ∧
    mut3ArenaScratchAliasing0Ulp.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4StatelessFenceForgotRevocation_preserves_oracle :
    mut4StatelessFenceForgotRevocation.vars = positiveSpec.vars ∧
    mut4StatelessFenceForgotRevocation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5StaleEpochWorkerAdmitted_preserves_oracle :
    mut5StaleEpochWorkerAdmitted.vars = positiveSpec.vars ∧
    mut5StaleEpochWorkerAdmitted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6ZeroGpuPressureWokeGpu_preserves_oracle :
    mut6ZeroGpuPressureWokeGpu.vars = positiveSpec.vars ∧
    mut6ZeroGpuPressureWokeGpu.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_persistent_arena_cluster_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerPersistentArenaClusterSpec.lean`.\n" ++
    "// POO-unified Persistent Zero-Alloc Speculative Tree Arena & Stateful Lock-Free\n" ++
    "// HTTP JEPA-WEAVE Cluster Session Registry + 6 oracle-preserving delta mutants."
  positive := positiveSpec
  mutants :=
    [ mut1WarmSpawnRegression,
      mut2WarmScratchReallocChurn,
      mut3ArenaScratchAliasing0Ulp,
      mut4StatelessFenceForgotRevocation,
      mut5StaleEpochWorkerAdmitted,
      mut6ZeroGpuPressureWokeGpu ]
  deltaBase := some "beyond_transformer_persistent_arena_cluster_base"

end Kontinuum.QuintProjection.BeyondTransformerPersistentArenaCluster
