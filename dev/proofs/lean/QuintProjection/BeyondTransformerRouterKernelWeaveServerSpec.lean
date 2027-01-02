import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Kontinuum's `Router.kernel-superwave`
(`Router × Kernel.STileLang` `256B` Superwave Co-Scheduler & Sub-Turn `<think>` `WEAVE` Handoff)
and `WEAVE × Server` Zero-Trust Self-Sharpening Epistemic Gateway
(`BeyondTransformerRouterKernelWeaveServerSpec.lean`):
  1. `routerKernelSuperwaveMixin` (`REQ-EDVM-33`):
     - `superwaveInterstageHbmSpillBytes == 0` & `unsealedSuperwaveTapeRecords == 0`,
     - `subturnWeaveHandoffBytes < subturnLocalColdReloadBytes`.
  2. `weaveServerClosedLoopGatewayMixin` (`REQ-EDVM-34`):
     - `gatewayRoutedToQuarantined == 0` & `gatewayCrossTenantLeaks == 0`,
     - `gatewayStaleL0Hits == 0`,
     - `gatewayCalibratedTreeSurvivedNodes < gatewayUncalibratedTreeSurvivedNodes`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerRouterKernelWeaveServer

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: `Router × Kernel.STileLang` `256B` Superwave & Sub-Turn `WEAVE` Handoff -/

def routerKernelSuperwaveMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "superwaveInterstageHbmSpillBytes", ty := .int, init := .int 0 },
          { name := "unsealedSuperwaveTapeRecords", ty := .int, init := .int 0 },
          { name := "subturnWeaveHandoffBytes", ty := .int, init := .int 16384 },
          { name := "subturnLocalColdReloadBytes", ty := .int, init := .int 262144 },
          { name := "completedKernelSuperwaves", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepRouterKernelSuperwaveAndSubturnHandoff",
            params := [{ name := "widePingPongOrCjkDriftProbe", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedKernelSuperwaves") (.int 128)],
            updates :=
              [ ("superwaveInterstageHbmSpillBytes", .int 0),
                ("unsealedSuperwaveTapeRecords", .int 0),
                ("subturnWeaveHandoffBytes",
                  QntExpr.ite (v "widePingPongOrCjkDriftProbe") (.int 2048) (.int 16384)),
                ("subturnLocalColdReloadBytes", .int 262144),
                ("completedKernelSuperwaves",
                  QntExpr.add (v "completedKernelSuperwaves") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invRouterKernelSuperwaveSafety",
            expr := .conj
              [ QntExpr.eq (v "superwaveInterstageHbmSpillBytes") (.int 0),
                QntExpr.eq (v "unsealedSuperwaveTapeRecords") (.int 0),
                QntExpr.lt (v "subturnWeaveHandoffBytes") (v "subturnLocalColdReloadBytes"),
                QntExpr.ge (v "completedKernelSuperwaves") (.int 0) ] } ] ]

/-! ## 2. Mixin B: `WEAVE × Server` Zero-Trust Closed-Loop Self-Sharpening Gateway -/

def weaveServerClosedLoopGatewayMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "gatewayRoutedToQuarantined", ty := .int, init := .int 0 },
          { name := "gatewayCrossTenantLeaks", ty := .int, init := .int 0 },
          { name := "gatewayStaleL0Hits", ty := .int, init := .int 0 },
          { name := "gatewayCalibratedTreeSurvivedNodes", ty := .int, init := .int 2 },
          { name := "gatewayUncalibratedTreeSurvivedNodes", ty := .int, init := .int 3 },
          { name := "completedGatewayClosedLoopTurns", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepWeaveServerClosedLoopGatewayTurn",
            params := [{ name := "byzantineSlashOrDredProbe", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedGatewayClosedLoopTurns") (.int 128)],
            updates :=
              [ ("gatewayRoutedToQuarantined", .int 0),
                ("gatewayCrossTenantLeaks", .int 0),
                ("gatewayStaleL0Hits", .int 0),
                ("gatewayCalibratedTreeSurvivedNodes",
                  QntExpr.ite (v "byzantineSlashOrDredProbe") (.int 1) (.int 2)),
                ("gatewayUncalibratedTreeSurvivedNodes", .int 3),
                ("completedGatewayClosedLoopTurns",
                  QntExpr.add (v "completedGatewayClosedLoopTurns") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invWeaveServerClosedLoopGatewaySafety",
            expr := .conj
              [ QntExpr.eq (v "gatewayRoutedToQuarantined") (.int 0),
                QntExpr.eq (v "gatewayCrossTenantLeaks") (.int 0),
                QntExpr.eq (v "gatewayStaleL0Hits") (.int 0),
                QntExpr.lt (v "gatewayCalibratedTreeSurvivedNodes")
                           (v "gatewayUncalibratedTreeSurvivedNodes"),
                QntExpr.ge (v "completedGatewayClosedLoopTurns") (.int 0) ] } ] ]

/-! ## 3. Positive Lifecycle Trace & Composed Specification -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerRouterKernelWeaveServerLifecycleTest",
      steps :=
        [ .call "stepRouterKernelSuperwaveAndSubturnHandoff" [.bool false],
          .call "stepRouterKernelSuperwaveAndSubturnHandoff" [.bool true],
          .call "stepWeaveServerClosedLoopGatewayTurn" [.bool false],
          .call "stepWeaveServerClosedLoopGatewayTurn" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedKernelSuperwaves") (.int 2),
              QntExpr.eq (v "superwaveInterstageHbmSpillBytes") (.int 0),
              QntExpr.eq (v "unsealedSuperwaveTapeRecords") (.int 0),
              QntExpr.eq (v "completedGatewayClosedLoopTurns") (.int 2),
              QntExpr.eq (v "gatewayRoutedToQuarantined") (.int 0),
              QntExpr.eq (v "gatewayCrossTenantLeaks") (.int 0),
              QntExpr.eq (v "gatewayStaleL0Hits") (.int 0) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ routerKernelSuperwaveMixin,
      weaveServerClosedLoopGatewayMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_router_kernel_weave_server_positive")

/-! ## 4. Six Kernel-Checked Oracle-Preserving Red-Team Mutants -/

def mutantUnfusedInterstageHbmSpill : QntSpec :=
  mkOracleMutant positiveSpec "neg_unfused_interstage_hbm_spill"
    (QntSpec.replaceActionUpdate "stepRouterKernelSuperwaveAndSubturnHandoff"
      "superwaveInterstageHbmSpillBytes" (.int 65536))

def mutantCorruptedSealEmitsTapeRecord : QntSpec :=
  mkOracleMutant positiveSpec "neg_corrupted_seal_emits_tape_record"
    (QntSpec.replaceActionUpdate "stepRouterKernelSuperwaveAndSubturnHandoff"
      "unsealedSuperwaveTapeRecords" (.int 1))

def mutantStaticRouterSubturnColdThrash : QntSpec :=
  mkOracleMutant positiveSpec "neg_static_router_subturn_cold_thrash"
    (QntSpec.replaceActionUpdate "stepRouterKernelSuperwaveAndSubturnHandoff"
      "subturnWeaveHandoffBytes" (.int 524288))

def mutantGatewayRoutesToByzantineQuarantinedNode : QntSpec :=
  mkOracleMutant positiveSpec "neg_gateway_routes_to_byzantine_quarantined_node"
    (QntSpec.replaceActionUpdate "stepWeaveServerClosedLoopGatewayTurn"
      "gatewayRoutedToQuarantined" (.int 1))

def mutantGatewayCrossTenantIngressLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_gateway_cross_tenant_ingress_leak"
    (QntSpec.replaceActionUpdate "stepWeaveServerClosedLoopGatewayTurn"
      "gatewayCrossTenantLeaks" (.int 1))

def mutantGatewayStaleL0HitAfterDred : QntSpec :=
  mkOracleMutant positiveSpec "neg_gateway_stale_l0_hit_after_dred"
    (QntSpec.replaceActionUpdate "stepWeaveServerClosedLoopGatewayTurn"
      "gatewayStaleL0Hits" (.int 1))

theorem mutantUnfusedInterstageHbmSpill_preserves_oracle :
    mutantUnfusedInterstageHbmSpill.vars = positiveSpec.vars ∧
    mutantUnfusedInterstageHbmSpill.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCorruptedSealEmitsTapeRecord_preserves_oracle :
    mutantCorruptedSealEmitsTapeRecord.vars = positiveSpec.vars ∧
    mutantCorruptedSealEmitsTapeRecord.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantStaticRouterSubturnColdThrash_preserves_oracle :
    mutantStaticRouterSubturnColdThrash.vars = positiveSpec.vars ∧
    mutantStaticRouterSubturnColdThrash.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantGatewayRoutesToByzantineQuarantinedNode_preserves_oracle :
    mutantGatewayRoutesToByzantineQuarantinedNode.vars = positiveSpec.vars ∧
    mutantGatewayRoutesToByzantineQuarantinedNode.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantGatewayCrossTenantIngressLeak_preserves_oracle :
    mutantGatewayCrossTenantIngressLeak.vars = positiveSpec.vars ∧
    mutantGatewayCrossTenantIngressLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantGatewayStaleL0HitAfterDred_preserves_oracle :
    mutantGatewayStaleL0HitAfterDred.vars = positiveSpec.vars ∧
    mutantGatewayStaleL0HitAfterDred.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_router_kernel_weave_server_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerRouterKernelWeaveServerSpec.lean`.\n" ++
    "// POO-unified Router.kernel-superwave 256B Co-Scheduler, Sub-Turn WEAVE Handoff &\n" ++
    "// WEAVE x Server Zero-Trust Self-Sharpening Epistemic Gateway + 6 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantUnfusedInterstageHbmSpill,
      mutantCorruptedSealEmitsTapeRecord,
      mutantStaticRouterSubturnColdThrash,
      mutantGatewayRoutesToByzantineQuarantinedNode,
      mutantGatewayCrossTenantIngressLeak,
      mutantGatewayStaleL0HitAfterDred ]
  deltaBase := some "beyond_transformer_router_kernel_weave_server_base"

end Kontinuum.QuintProjection.BeyondTransformerRouterKernelWeaveServer
