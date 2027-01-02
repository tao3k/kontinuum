import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Delimited-Continuation
Single-Dataplane Convergence (`DC-1..DC-4`):
  - Actor-local SRFI-226 prompt/sink isolation across concurrent streams (`DC-1`)
  - Three-exit think-close parity (`natural`, `stability-forced`, `premature-eos-forced`) (`DC-2`)
  - Fail-closed `64 MiB` reference-oracle GGUF size fence routing real checkpoints to `gateway` (`DC-3`)
  - Reference-oracle `F32`/`F16` KV coherence (`DC-4`)
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.DelimitedSingleDataplaneConvergence

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Actor-Local SRFI-226 Isolation & Think-Close Parity (`DC-1`, `DC-2`) -/

def actorIsolationAndThinkParityMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "dcStage", ty := .int, init := .int 0 },
          { name := "crossActorBleed", ty := .int, init := .int 0 },
          { name := "siblingAborted", ty := .int, init := .int 0 },
          { name := "thinkExitParityDrift", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepConcurrentActorAbortIsolated",
            params := [],
            guards := [ QntExpr.eq (v "dcStage") (.int 0) ],
            updates :=
              [ ("dcStage", .int 1),
                ("crossActorBleed", .int 0),
                ("siblingAborted", .int 0) ] },
          { name := "stepThreeExitThinkCloseParity",
            params := [],
            guards := [ QntExpr.eq (v "dcStage") (.int 1) ],
            updates :=
              [ ("dcStage", .int 2),
                ("thinkExitParityDrift", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroCrossActorBleed",
            expr := QntExpr.eq (v "crossActorBleed") (.int 0) },
          { name := "invZeroSiblingAborted",
            expr := QntExpr.eq (v "siblingAborted") (.int 0) },
          { name := "invZeroThinkExitParityDrift",
            expr := QntExpr.eq (v "thinkExitParityDrift") (.int 0) } ] ]

/-! ## 2. Mixin B: Fail-Closed Reference Size Fence & Single-Dataplane Routing (`DC-3`, `DC-4`) -/

def failClosedReferenceFenceMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "fenceStage", ty := .int, init := .int 0 },
          { name := "silentUnhydratedGgufLoads", ty := .int, init := .int 0 },
          { name := "defaultF16KvRejections", ty := .int, init := .int 0 },
          { name := "realModelRoutedOutsideGateway", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepRejectOversizedReferenceGguf",
            params := [],
            guards := [ QntExpr.eq (v "fenceStage") (.int 0) ],
            updates :=
              [ ("fenceStage", .int 1),
                ("silentUnhydratedGgufLoads", .int 0),
                ("realModelRoutedOutsideGateway", .int 0) ] },
          { name := "stepAdmitReferenceOracleF16Kv",
            params := [],
            guards := [ QntExpr.eq (v "fenceStage") (.int 1) ],
            updates :=
              [ ("fenceStage", .int 2),
                ("defaultF16KvRejections", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSilentUnhydratedGgufLoads",
            expr := QntExpr.eq (v "silentUnhydratedGgufLoads") (.int 0) },
          { name := "invZeroDefaultF16KvRejections",
            expr := QntExpr.eq (v "defaultF16KvRejections") (.int 0) },
          { name := "invZeroRealModelRoutedOutsideGateway",
            expr := QntExpr.eq (v "realModelRoutedOutsideGateway") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runDelimitedSingleDataplaneConvergenceLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepConcurrentActorAbortIsolated" [],
          .call "stepThreeExitThinkCloseParity" [],
          .call "stepRejectOversizedReferenceGguf" [],
          .call "stepAdmitReferenceOracleF16Kv" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ actorIsolationAndThinkParityMixin,
      failClosedReferenceFenceMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "delimited_single_dataplane_convergence_positive")

def mut1CrossActorCallbackClobber : QntSpec :=
  mkOracleMutant positiveSpec "neg_cross_actor_callback_clobber"
    (QntSpec.replaceActionUpdate "stepConcurrentActorAbortIsolated"
      "crossActorBleed" (.int 1))

def mut2SiblingUnwoundBySharedTag : QntSpec :=
  mkOracleMutant positiveSpec "neg_sibling_unwound_by_shared_tag"
    (QntSpec.replaceActionUpdate "stepConcurrentActorAbortIsolated"
      "siblingAborted" (.int 1))

def mut3ForcedThinkExitSkipsCertClose : QntSpec :=
  mkOracleMutant positiveSpec "neg_forced_think_exit_skips_cert_close"
    (QntSpec.replaceActionUpdate "stepThreeExitThinkCloseParity"
      "thinkExitParityDrift" (.int 1))

def mut4SilentOversizedSyntheticWeights : QntSpec :=
  mkOracleMutant positiveSpec "neg_silent_oversized_synthetic_weights"
    (QntSpec.replaceActionUpdate "stepRejectOversizedReferenceGguf"
      "silentUnhydratedGgufLoads" (.int 1))

def mut5RealCheckpointBypassesGateway : QntSpec :=
  mkOracleMutant positiveSpec "neg_real_checkpoint_bypasses_gateway"
    (QntSpec.replaceActionUpdate "stepRejectOversizedReferenceGguf"
      "realModelRoutedOutsideGateway" (.int 1))

def mut6DefaultF16KvRejected : QntSpec :=
  mkOracleMutant positiveSpec "neg_default_f16_kv_rejected"
    (QntSpec.replaceActionUpdate "stepAdmitReferenceOracleF16Kv"
      "defaultF16KvRejections" (.int 1))

theorem mut1CrossActorCallbackClobber_preserves_oracle :
    mut1CrossActorCallbackClobber.vars = positiveSpec.vars ∧
    mut1CrossActorCallbackClobber.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2SiblingUnwoundBySharedTag_preserves_oracle :
    mut2SiblingUnwoundBySharedTag.vars = positiveSpec.vars ∧
    mut2SiblingUnwoundBySharedTag.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3ForcedThinkExitSkipsCertClose_preserves_oracle :
    mut3ForcedThinkExitSkipsCertClose.vars = positiveSpec.vars ∧
    mut3ForcedThinkExitSkipsCertClose.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4SilentOversizedSyntheticWeights_preserves_oracle :
    mut4SilentOversizedSyntheticWeights.vars = positiveSpec.vars ∧
    mut4SilentOversizedSyntheticWeights.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5RealCheckpointBypassesGateway_preserves_oracle :
    mut5RealCheckpointBypassesGateway.vars = positiveSpec.vars ∧
    mut5RealCheckpointBypassesGateway.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6DefaultF16KvRejected_preserves_oracle :
    mut6DefaultF16KvRejected.vars = positiveSpec.vars ∧
    mut6DefaultF16KvRejected.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/delimited_single_dataplane_convergence_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/DelimitedSingleDataplaneConvergenceSpec.lean`.\n" ++
    "// POO-unified Delimited-Continuation Single-Dataplane Convergence (`DC-1..DC-4`) + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1CrossActorCallbackClobber,
      mut2SiblingUnwoundBySharedTag,
      mut3ForcedThinkExitSkipsCertClose,
      mut4SilentOversizedSyntheticWeights,
      mut5RealCheckpointBypassesGateway,
      mut6DefaultF16KvRejected ]

end Kontinuum.QuintProjection.DelimitedSingleDataplaneConvergence
