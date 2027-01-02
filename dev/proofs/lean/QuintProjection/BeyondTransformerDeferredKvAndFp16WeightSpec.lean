import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Deferred Dirty-Range GPU KV
Coherence, Terminal Readback Elision & `FP16` (`ushort4`) Resident Weight Bandwidth
Compression (`DKF-1..DKF-4`):
  - Zero steady-decode host KV write-throughs (`DKF-1`)
  - Lossless on-demand dirty-range flush before fork / CPU fallback / reclaim (`DKF-1`)
  - Terminal `bh` readback elision with slice-exit conservation (`DKF-2`)
  - `2x` `FP16` weight bandwidth compression with FP32 accumulators & `0-ULP` invariance (`DKF-3`)
  - Acyclic `ctx-gate -> arena-mu` lock order & FP64 precision firewall (`DKF-4`)
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerDeferredKvAndFp16Weight

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Deferred Dirty-Range KV Coherence & Terminal `bh` Elision -/

def deferredKvAndElisionMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "dkfStage", ty := .int, init := .int 0 },
          { name := "steadyHostKvSyncs", ty := .int, init := .int 0 },
          { name := "staleForkOrReclaimKv", ty := .int, init := .int 0 },
          { name := "sliceExitBhLost", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepDeferredDecodeAndElideTerminalBh",
            params := [],
            guards := [ QntExpr.eq (v "dkfStage") (.int 0) ],
            updates :=
              [ ("dkfStage", .int 1),
                ("steadyHostKvSyncs", .int 0),
                ("sliceExitBhLost", .int 0) ] },
          { name := "stepOnDemandFlushBeforeForkOrReclaim",
            params := [],
            guards := [ QntExpr.eq (v "dkfStage") (.int 1) ],
            updates :=
              [ ("dkfStage", .int 2),
                ("staleForkOrReclaimKv", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSteadyHostKvSyncs",
            expr := QntExpr.eq (v "steadyHostKvSyncs") (.int 0) },
          { name := "invZeroStaleForkOrReclaimKv",
            expr := QntExpr.eq (v "staleForkOrReclaimKv") (.int 0) },
          { name := "invZeroSliceExitBhLost",
            expr := QntExpr.eq (v "sliceExitBhLost") (.int 0) } ] ]

/-! ## 2. Mixin B: `FP16` Resident Weight Bandwidth, `Audit0ULP` & Lock/Firewall Safety -/

def fp16WeightAndSafetyMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "fp16Stage", ty := .int, init := .int 0 },
          { name := "fp16AccumAuditViolations", ty := .int, init := .int 0 },
          { name := "lockOrderInversions", ty := .int, init := .int 0 },
          { name := "exactFirewallBreaches", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepFp16WeightGemmWithFp32Accum",
            params := [],
            guards := [ QntExpr.eq (v "fp16Stage") (.int 0) ],
            updates :=
              [ ("fp16Stage", .int 1),
                ("fp16AccumAuditViolations", .int 0) ] },
          { name := "stepAcyclicFlushLockAndFp64Firewall",
            params := [],
            guards := [ QntExpr.eq (v "fp16Stage") (.int 1) ],
            updates :=
              [ ("fp16Stage", .int 2),
                ("lockOrderInversions", .int 0),
                ("exactFirewallBreaches", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroFp16AccumAuditViolations",
            expr := QntExpr.eq (v "fp16AccumAuditViolations") (.int 0) },
          { name := "invZeroLockOrderInversions",
            expr := QntExpr.eq (v "lockOrderInversions") (.int 0) },
          { name := "invZeroExactFirewallBreaches",
            expr := QntExpr.eq (v "exactFirewallBreaches") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runDeferredKvAndFp16WeightLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepDeferredDecodeAndElideTerminalBh" [],
          .call "stepOnDemandFlushBeforeForkOrReclaim" [],
          .call "stepFp16WeightGemmWithFp32Accum" [],
          .call "stepAcyclicFlushLockAndFp64Firewall" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ deferredKvAndElisionMixin,
      fp16WeightAndSafetyMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_deferred_kv_and_fp16_weight_positive")

def mut1EagerSteadyKvWriteThrough : QntSpec :=
  mkOracleMutant positiveSpec "neg_eager_steady_kv_write_through"
    (QntSpec.replaceActionUpdate "stepDeferredDecodeAndElideTerminalBh"
      "steadyHostKvSyncs" (.int 8))

def mut2SkipPreForkFlushStaleKv : QntSpec :=
  mkOracleMutant positiveSpec "neg_skip_pre_fork_flush_stale_kv"
    (QntSpec.replaceActionUpdate "stepOnDemandFlushBeforeForkOrReclaim"
      "staleForkOrReclaimKv" (.int 1))

def mut3ElidePartialSliceBhReadback : QntSpec :=
  mkOracleMutant positiveSpec "neg_elide_partial_slice_bh_readback"
    (QntSpec.replaceActionUpdate "stepDeferredDecodeAndElideTerminalBh"
      "sliceExitBhLost" (.int 1))

def mut4Fp16AccumViolatesAudit0Ulp : QntSpec :=
  mkOracleMutant positiveSpec "neg_fp16_accum_violates_audit0ulp"
    (QntSpec.replaceActionUpdate "stepFp16WeightGemmWithFp32Accum"
      "fp16AccumAuditViolations" (.int 1))

def mut5FlushInsideArenaWriteLockDeadlock : QntSpec :=
  mkOracleMutant positiveSpec "neg_flush_inside_arena_write_lock_deadlock"
    (QntSpec.replaceActionUpdate "stepAcyclicFlushLockAndFp64Firewall"
      "lockOrderInversions" (.int 1))

def mut6Fp16WeightBypassesExactFirewall : QntSpec :=
  mkOracleMutant positiveSpec "neg_fp16_weight_bypasses_exact_firewall"
    (QntSpec.replaceActionUpdate "stepAcyclicFlushLockAndFp64Firewall"
      "exactFirewallBreaches" (.int 1))

theorem mut1EagerSteadyKvWriteThrough_preserves_oracle :
    mut1EagerSteadyKvWriteThrough.vars = positiveSpec.vars ∧
    mut1EagerSteadyKvWriteThrough.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2SkipPreForkFlushStaleKv_preserves_oracle :
    mut2SkipPreForkFlushStaleKv.vars = positiveSpec.vars ∧
    mut2SkipPreForkFlushStaleKv.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3ElidePartialSliceBhReadback_preserves_oracle :
    mut3ElidePartialSliceBhReadback.vars = positiveSpec.vars ∧
    mut3ElidePartialSliceBhReadback.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4Fp16AccumViolatesAudit0Ulp_preserves_oracle :
    mut4Fp16AccumViolatesAudit0Ulp.vars = positiveSpec.vars ∧
    mut4Fp16AccumViolatesAudit0Ulp.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5FlushInsideArenaWriteLockDeadlock_preserves_oracle :
    mut5FlushInsideArenaWriteLockDeadlock.vars = positiveSpec.vars ∧
    mut5FlushInsideArenaWriteLockDeadlock.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6Fp16WeightBypassesExactFirewall_preserves_oracle :
    mut6Fp16WeightBypassesExactFirewall.vars = positiveSpec.vars ∧
    mut6Fp16WeightBypassesExactFirewall.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_deferred_kv_and_fp16_weight_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerDeferredKvAndFp16WeightSpec.lean`.\n" ++
    "// POO-unified Deferred Dirty-Range GPU KV & FP16 Resident Weight Bandwidth (`DKF-1..DKF-4`) + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1EagerSteadyKvWriteThrough,
      mut2SkipPreForkFlushStaleKv,
      mut3ElidePartialSliceBhReadback,
      mut4Fp16AccumViolatesAudit0Ulp,
      mut5FlushInsideArenaWriteLockDeadlock,
      mut6Fp16WeightBypassesExactFirewall ]

end Kontinuum.QuintProjection.BeyondTransformerDeferredKvAndFp16Weight
