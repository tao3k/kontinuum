;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO contracts & scope for the Three-Node `serve-ensemble`
;;; Homogeneous-Silicon vs Heterogeneous-Interference Federated `tile-catalog`
;;; Capsule Gossip & Coupled Quiescent Admin Scenario
;;; (`scenarios/federated-tile-catalog-gossip/types.ss`, ZERO `Any`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type
                 define-type Type Function. Record Symbol String Bool Keyword Or)
        :tao3k/kontinuum/std/contracts/types)

(export
  FederatedCatalogGossipReportContract
  FederatedTileCatalogGossipContractsType
  FederatedTileCatalogGossipScopeType)

(define-type FederatedCatalogGossipReportContract
  (.cc (Record ok?:                                  [Bool]
               alpha-platform-id:                    [Symbol]
               beta-platform-id:                     [Symbol]
               gamma-platform-id:                    [Symbol]
               promoted-unique-ops:                  [PositiveInt]
               verified-backends-count:              [PositiveInt]
               beta-bundle-digest:                   [String]
               beta-capsule-seal:                    [String]
               heterogeneous-cuda-blocked?:          [Bool]
               sram-ceiling-mismatch-blocked?:       [Bool]
               tampered-fnv-seal-blocked?:           [Bool]
               untrusted-rogue-did-403-blocked?:     [Bool]
               pareto-regression-blocked?:           [Bool]
               shadow-synthesis-five-backend-blocked?: [Bool]
               homogeneous-cohort-routing-isolated?: [Bool]
               duplicate-replay-deduplicated?:       [Bool]
               mid-turn-staged-without-tear?:        [Bool]
               quiescent-promoted-epoch:             [PositiveInt]
               admitted-speedup-bps:                 [PositiveInt]
               user-case-lock-preserved?:            [Bool]
               tcp-wire-federated-roundtrip-ok?:     [Bool]
               coupled-status-and-rollback-ok?:      [Bool]
               weight-reloads:                       [NonNegativeInt]
               torn-reads:                           [NonNegativeInt])
       identity: 'kontinuum.scenarios.federated-tile-catalog-gossip.report))

(define-type FederatedTileCatalogGossipContractsType
  (.cc (Record gossip-report: [Type])
       identity: 'federated-tile-catalog-gossip/contracts
       sealed: #t))

(define-type FederatedTileCatalogGossipScopeType
  (.cc (Record contracts: [FederatedTileCatalogGossipContractsType]
               run-federated-tile-catalog-gossip-fixture!:
               [(.cc Function. inputs: []
                               rest: (Or Keyword DomainValueType)
                               outputs: [FederatedCatalogGossipReportContract])]
               federated-catalog-gossip-report->hash:
               [(.cc Function. inputs: [FederatedCatalogGossipReportContract]
                               outputs: [DomainValueType])]
               federated-catalog-gossip-report->json:
               [(.cc Function. inputs: [FederatedCatalogGossipReportContract]
                               outputs: [String])])
       identity: 'federated-tile-catalog-gossip/scope
       sealed: #t))
