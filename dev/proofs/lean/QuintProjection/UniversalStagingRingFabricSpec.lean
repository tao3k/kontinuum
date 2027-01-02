import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Specification for the Layer-4 Universal Staging Ring,
Roofline x Shannon First Law Fabric, True-Multicore UC Escape, and Bucket-0
Super-Byzantine CRDT Gossip (`UniversalStagingRingFabricSpec.lean`).

Assembles Axes A-D from `FabricMixinBase` via `QntSpec.stack` (zero duplicate
framing, zero duplicate invariant plumbing) and derives 6 kernel-checked
oracle-preserving red-team delta mutants sharing `deltaBase`.
Axes E-H (SRFI-226/230/Zero-GC, macOS TB5, Linux RoCEv2/IB, Huawei Ascend P2P)
are projected in sibling `FabricBackendsAndOneshotSpec.lean` to keep every
emitted `.qnt` artifact modular and strictly under 800 LOC.
-/

namespace Kontinuum.QuintProjection.UniversalStagingRingFabric

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

def positiveRuns : List QntRun :=
  [ { name := "positiveUnifiedFabricLifecycleTest",
      steps :=
        [ .call "emitShannonCodedCapsule" [.int 8388608, .int 1048512, .int 4194304],
          .call "acquireBucketTwoSlot" [],
          .call "releaseBucketTwoSlot" [],
          .call "beginBucketThreeSigmaWrite" [],
          .call "injectSigkillMidWriteAndTakeover" [],
          .call "beginBucketThreeSigmaWrite" [],
          .call "commitBucketThreePingPong" [],
          .call "routePeerCapsule" [.int 9],
          .call "routePeerCapsule" [.int 10],
          .call "injectUcWireDrop" [],
          .call "recoverViaFastNackIpEscape" [],
          .call "admitBucketZeroGossip" [.int 1, .int 1, .int 105, .int 80],
          .call "admitBucketZeroGossip" [.int 2, .int 1, .int 106, .int 80],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "qpEvictDeflections") (.int 1),
              QntExpr.eq (v "ucEscapeRetries") (.int 1),
              QntExpr.eq (v "byzantineRejected") (.int 1),
              QntExpr.eq (v "planeAPoisonCount") (.int 0),
              QntExpr.eq (v "b3CommittedGen") (.int 2) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ shannonRooflineMixin,
      stagingArenaBitmapMixin,
      multicoreUcEscapeMixin,
      byzantineBucketZeroGossipMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "universal_staging_ring_fabric_positive")

/-! ## 6 Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def mutantRawKvBreaksShannonCap : QntSpec :=
  mkOracleMutant positiveSpec "neg_raw_kv_breaks_shannon_roofline_cap"
    (QntSpec.injectAction
      { name := "bugShipRawKvOverBucketCap",
        updates :=
          [ ("wireCapsuleBytes", .int 16777216),
            ("shannonViolationCount", .int 1) ] })

def mutantNaiveModOverwritesDma : QntSpec :=
  mkOracleMutant positiveSpec "neg_naive_mod_slot_overwrites_inflight_dma"
    (QntSpec.injectAction
      { name := "bugNaiveTailModAliasDma",
        guards := [QntExpr.eq (v "b2FreeSlots") (.int 0)],
        updates := [("dmaOverwriteCount", .int 1)] })

def mutantSingleSlotSigkillTorn : QntSpec :=
  mkOracleMutant positiveSpec "neg_single_slot_bucket_three_sigkill_corrupts_sigma"
    (QntSpec.replaceActionUpdate "injectSigkillMidWriteAndTakeover"
      "sigkillTornCount" (QntExpr.add (v "sigkillTornCount") (.int 1)))

def mutantTenQpOverflowWithoutEscape : QntSpec :=
  mkOracleMutant positiveSpec "neg_ten_qp_overflow_without_ip_deflection"
    (QntSpec.replaceActionUpdate "routePeerCapsule" "activeUcQps"
      (QntExpr.ite (QntExpr.ge (v "peerSlot") (.int 10))
        (QntExpr.add (v "peerSlot") (.int 1))
        (v "activeUcQps")))

def mutantTxCqOnlyUcSilentDrop : QntSpec :=
  mkOracleMutant positiveSpec "neg_txcq_only_uc_drop_silently_loses_frame"
    (QntSpec.replaceActionUpdate "recoverViaFastNackIpEscape"
      "silentDropCount" (QntExpr.add (v "silentDropCount") (.int 1)))

def mutantByzantineRiskPoisonsPlaneA : QntSpec :=
  mkOracleMutant positiveSpec "neg_byzantine_high_risk_poisons_plane_a"
    (QntSpec.replaceActionUpdate "admitBucketZeroGossip"
      "planeAPoisonCount"
      (QntExpr.ite (QntExpr.gt (v "riskMnats") (.int 105))
        (QntExpr.add (v "planeAPoisonCount") (.int 1))
        (v "planeAPoisonCount")))

theorem mutantRawKvBreaksShannonCap_preserves_oracle :
    mutantRawKvBreaksShannonCap.vars = positiveSpec.vars ∧
    mutantRawKvBreaksShannonCap.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.injectAction_oraclePreserving _)

theorem mutantNaiveModOverwritesDma_preserves_oracle :
    mutantNaiveModOverwritesDma.vars = positiveSpec.vars ∧
    mutantNaiveModOverwritesDma.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.injectAction_oraclePreserving _)

theorem mutantSingleSlotSigkillTorn_preserves_oracle :
    mutantSingleSlotSigkillTorn.vars = positiveSpec.vars ∧
    mutantSingleSlotSigkillTorn.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTenQpOverflowWithoutEscape_preserves_oracle :
    mutantTenQpOverflowWithoutEscape.vars = positiveSpec.vars ∧
    mutantTenQpOverflowWithoutEscape.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTxCqOnlyUcSilentDrop_preserves_oracle :
    mutantTxCqOnlyUcSilentDrop.vars = positiveSpec.vars ∧
    mutantTxCqOnlyUcSilentDrop.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantByzantineRiskPoisonsPlaneA_preserves_oracle :
    mutantByzantineRiskPoisonsPlaneA.vars = positiveSpec.vars ∧
    mutantByzantineRiskPoisonsPlaneA.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/universal_staging_ring_fabric_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/UniversalStagingRingFabricSpec.lean`.\n" ++
    "// POO-unified Axes A-D: Roofline x Shannon First Law, 32 MiB Universal Staging Ring,\n" ++
    "// True-Multicore UC Escape, and Bucket-0 Super-Byzantine CRDT Gossip + 6 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantRawKvBreaksShannonCap,
      mutantNaiveModOverwritesDma,
      mutantSingleSlotSigkillTorn,
      mutantTenQpOverflowWithoutEscape,
      mutantTxCqOnlyUcSilentDrop,
      mutantByzantineRiskPoisonsPlaneA ]
  deltaBase := some "universal_staging_ring_fabric_base"

end Kontinuum.QuintProjection.UniversalStagingRingFabric
