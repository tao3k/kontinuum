;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +manifest-converged-topology)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/residency/topology-governor
                 AffinityScoreRecord?
                 SlaEvacuationPlanRecord?
                 TopologyRebalanceRecord?
                 TopologyGovernorCoordinator?))

(export AffinityScoreRecordType
        SlaEvacuationPlanRecordType
        TopologyRebalanceRecordType
        TopologyGovernorCoordinatorType
        SlaTierType
        AffinityDecisionType
        RebalanceActionType
        ManifestConvergedTopologyExportsType
        EmmuManifestConvergedTopologyFeatureContract)

(define-type (AffinityScoreRecordType @ Type.)
  identity: 'emmu/affinity-score-record
  .element?: AffinityScoreRecord?)

(define-type (SlaEvacuationPlanRecordType @ Type.)
  identity: 'emmu/sla-evacuation-plan-record
  .element?: SlaEvacuationPlanRecord?)

(define-type (TopologyRebalanceRecordType @ Type.)
  identity: 'emmu/topology-rebalance-record
  .element?: TopologyRebalanceRecord?)

(define-type (TopologyGovernorCoordinatorType @ Type.)
  identity: 'emmu/topology-governor-coordinator
  .element?: TopologyGovernorCoordinator?)

(define-type (SlaTierType @ Type.)
  identity: 'emmu/sla-tier
  .element?: (lambda (x)
               (and (memq x '(critical
                              interactive
                              batch)) #t)))

(define-type (AffinityDecisionType @ Type.)
  identity: 'emmu/affinity-decision
  .element?: (lambda (x)
               (and (memq x '(eligible
                              unavailable
                              rejected)) #t)))

(define-type (RebalanceActionType @ Type.)
  identity: 'emmu/rebalance-action
  .element?: (lambda (x)
               (and (memq x '(noop
                              rebalance
                              cooldown
                              reject)) #t)))

(define-type ManifestConvergedTopologyExportsType
  (.cc (Record
         feature: [(Exactly 'manifest-converged-topology)]
         library: [(Exactly 'tao3k/kontinuum/runtime/residency/features/manifest-converged-topology/interface)]
         topology-governor-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-topology-governor?: [(.cc Function. inputs: [] outputs: [Bool])]
         emmu-distributed-control-routes-manifest: [(.cc Function. inputs: [] outputs: [List])]
         emmu-distributed-control-primary-route?: [(.cc Function. inputs: [String String] outputs: [Bool])]
         make-topology-governor-coordinator: [(.cc Function. inputs: [String] outputs: [TopologyGovernorCoordinatorType])]
         topology-governor-compute-seal: [(.cc Function. inputs: [Integer Integer Integer Integer Integer String] outputs: [String])]
         topology-governor-verify-seal: [(.cc Function. inputs: [Integer Integer Integer Integer Integer String String] outputs: [Bool])]
         topology-governor-score-peer!: [(.cc Function. inputs: [TopologyGovernorCoordinatorType String Integer Integer Integer Integer Integer Integer Integer Bool Bool Bool] outputs: [AffinityScoreRecordType])]
         topology-governor-rank-peers!: [(.cc Function. inputs: [TopologyGovernorCoordinatorType Integer List] outputs: [List])]
         topology-governor-plan-sla-evacuation!: [(.cc Function. inputs: [TopologyGovernorCoordinatorType String Integer List List] outputs: [Bool Integer SlaEvacuationPlanRecordType Integer])]
         topology-governor-evaluate-rebalance!: [(.cc Function. inputs: [TopologyGovernorCoordinatorType Integer Integer Integer Integer Integer Integer Integer Integer Integer String] outputs: [Bool Integer TopologyRebalanceRecordType])]
         topology-governor-last-epoch: [(.cc Function. inputs: [TopologyGovernorCoordinatorType] outputs: [Integer])]
         topology-governor-telemetry: [(.cc Function. inputs: [TopologyGovernorCoordinatorType] outputs: [List])])))

(define-type (EmmuManifestConvergedTopologyFeatureContract @ Type.)
  identity: 'emmu/manifest-converged-topology-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'manifest-converged-topology)
         (let ((exports (.ref x 'manifest-converged-topology)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature library
                         topology-governor-caps
                         emmu-has-topology-governor?
                         emmu-distributed-control-routes-manifest
                         emmu-distributed-control-primary-route?
                         make-topology-governor-coordinator
                         topology-governor-compute-seal
                         topology-governor-verify-seal
                         topology-governor-score-peer!
                         topology-governor-rank-peers!
                         topology-governor-plan-sla-evacuation!
                         topology-governor-evaluate-rebalance!
                         topology-governor-last-epoch
                         topology-governor-telemetry))
                (eq? (.ref exports 'feature) 'manifest-converged-topology)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/residency/features/manifest-converged-topology/interface)
                (procedure? (.ref exports 'topology-governor-caps))
                (procedure? (.ref exports 'emmu-has-topology-governor?))
                (procedure? (.ref exports 'emmu-distributed-control-routes-manifest))
                (procedure? (.ref exports 'emmu-distributed-control-primary-route?))
                (procedure? (.ref exports 'make-topology-governor-coordinator))
                (procedure? (.ref exports 'topology-governor-compute-seal))
                (procedure? (.ref exports 'topology-governor-verify-seal))
                (procedure? (.ref exports 'topology-governor-score-peer!))
                (procedure? (.ref exports 'topology-governor-rank-peers!))
                (procedure? (.ref exports 'topology-governor-plan-sla-evacuation!))
                (procedure? (.ref exports 'topology-governor-evaluate-rebalance!))
                (procedure? (.ref exports 'topology-governor-last-epoch))
                (procedure? (.ref exports 'topology-governor-telemetry)))))))
