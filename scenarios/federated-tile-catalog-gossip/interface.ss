;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Scenarios.federated-tile-catalog-gossip`
;;; (`scenarios/federated-tile-catalog-gossip/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export FederatedTileCatalogGossip)

(.def FederatedTileCatalogGossip
  identity: 'federated-tile-catalog-gossip
  tags: '(kontinuum
          kontinuum.layer.scenario
          kontinuum.cap.homogeneous-silicon-federated-gossip
          kontinuum.cap.tile-catalog-config-governance
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: FederatedTileCatalogGossipScopeType
      exports:
      (.o contracts:
          (.o gossip-report: impl.FederatedCatalogGossipReportContract)
          run-federated-tile-catalog-gossip-fixture!: impl.run-federated-tile-catalog-gossip-fixture!
          federated-catalog-gossip-report->hash:      impl.federated-catalog-gossip-report->hash
          federated-catalog-gossip-report->json:      impl.federated-catalog-gossip-report->json))
  features: (.o))
