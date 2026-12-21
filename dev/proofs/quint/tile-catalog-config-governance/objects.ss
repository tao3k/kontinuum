;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export TileCatalogConfigGovernanceDescriptor
        TileCatalogConfigGovernanceFunflow)

(.def TileCatalogConfigGovernanceDescriptor
  model-id: 'tile-catalog-config-governance
  spec-file: "dev/proofs/quint/tile-catalog-config-governance/tile_catalog_config_governance.qnt"
  adversarial-file: "dev/proofs/quint/tile-catalog-config-governance/tile_catalog_config_governance_adversarial.qnt"
  invariants: '(invColdSlotsImmutableOnline
                invUserCaseStrictlyDominatesEvolution
                invFourLayerBootPrecedenceSound
                invDoctorBlocksUnsealedBundle
                invSealRequiredAndZeroEvalPinned
                invQuiescentReloadZeroMidTurnTears
                invRollbackMonotonicAndSafe
                invHomogeneousSiliconGossipFirewall
                invFederatedCapsuleSealVerified
                invUntrustedPeerDidBlocked))

(def TileCatalogConfigGovernanceFunflow
  (make-formal-proof-funflow
    identity: 'tile-catalog-config-governance
    scope-paths: '("profiles/config/tile-catalog.ss"
                   "runtime/config/dynamic-config-coupled.ss"
                   "runtime/config/dynamic-config-io.ss"
                   "runtime/config/active-snapshot.ss"
                   "runtime/config/dynamic-config-cli.ss"
                   "server/http-plane/serve-boot-config.ss"
                   "server/http-plane/tile-crucible-serving.ss"
                   "server/scheduler-plane/crucible-cadence-stage.ss"
                   "server/scheduler-plane/crucible-federated-gossip.ss"
                   "scenarios/federated-tile-catalog-gossip/objects.ss")
    quint-spec: "dev/proofs/quint/tile-catalog-config-governance/tile_catalog_config_governance.qnt"
    quint-adversarial: "dev/proofs/quint/tile-catalog-config-governance/tile_catalog_config_governance_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/TileCatalogGovernanceAndFederatedGossipSafety.lean"
                   "dev/proofs/lean/ShannonBoundaryCapacityAndAntiHackingSafety.lean")))
