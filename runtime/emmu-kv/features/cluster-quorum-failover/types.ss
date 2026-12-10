;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +cluster-quorum-failover)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover
                 QuorumLeaseRecord?
                 PeerCircuitBreaker?
                 HandoffTxRecord?
                 ClusterQuorumFailoverCoordinator?))

(export QuorumLeaseRecordType
        PeerCircuitBreakerType
        HandoffTxRecordType
        ClusterQuorumFailoverCoordinatorType
        QuorumLeaseStatusType
        CircuitBreakerStateType
        HandoffTxPhaseType
        ClusterQuorumFailoverExportsType
        EmmuClusterQuorumFailoverFeatureContract)

(define-type (QuorumLeaseRecordType @ Type.)
  identity: 'emmu/quorum-lease-record
  .element?: QuorumLeaseRecord?)

(define-type (PeerCircuitBreakerType @ Type.)
  identity: 'emmu/peer-circuit-breaker
  .element?: PeerCircuitBreaker?)

(define-type (HandoffTxRecordType @ Type.)
  identity: 'emmu/handoff-tx-record
  .element?: HandoffTxRecord?)

(define-type (ClusterQuorumFailoverCoordinatorType @ Type.)
  identity: 'emmu/cluster-quorum-failover-coordinator
  .element?: ClusterQuorumFailoverCoordinator?)

(define-type (QuorumLeaseStatusType @ Type.)
  identity: 'emmu/quorum-lease-status
  .element?: (lambda (x)
               (and (memq x '(granted
                              fenced
                              no-quorum
                              forbidden
                              invalid)) #t)))

(define-type (CircuitBreakerStateType @ Type.)
  identity: 'emmu/circuit-breaker-state
  .element?: (lambda (x)
               (and (memq x '(closed
                              open
                              half-open)) #t)))

(define-type (HandoffTxPhaseType @ Type.)
  identity: 'emmu/handoff-tx-phase
  .element?: (lambda (x)
               (and (memq x '(idle
                              prepared
                              committed
                              aborted)) #t)))

(define-type ClusterQuorumFailoverExportsType
  (.cc (Record
         feature: [(Exactly 'cluster-quorum-failover)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/cluster-quorum-failover/interface)]
         cluster-quorum-failover-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-cluster-quorum-failover?: [(.cc Function. inputs: [] outputs: [Bool])]
         make-cluster-quorum-failover-coordinator: [(.cc Function. inputs: [String] outputs: [ClusterQuorumFailoverCoordinatorType])]
         cluster-quorum-hash-id: [(.cc Function. inputs: [String] outputs: [Integer])]
         cluster-quorum-acquire-lease!: [(.cc Function. inputs: [ClusterQuorumFailoverCoordinatorType String Integer String Integer Integer] outputs: [Bool Integer QuorumLeaseStatusType])]
         cluster-quorum-step-circuit!: [(.cc Function. inputs: [ClusterQuorumFailoverCoordinatorType String] outputs: [Bool Integer CircuitBreakerStateType])]
         cluster-quorum-peer-allowed?: [(.cc Function. inputs: [ClusterQuorumFailoverCoordinatorType String] outputs: [Bool])]
         cluster-quorum-compute-tx-seal: [(.cc Function. inputs: [Integer String String String Integer Integer Integer] outputs: [String])]
         cluster-quorum-verify-tx-seal: [(.cc Function. inputs: [Integer String String String Integer Integer Integer] outputs: [Bool])]
         cluster-quorum-step-tx!: [(.cc Function. inputs: [ClusterQuorumFailoverCoordinatorType String String Integer String String] outputs: [Bool Integer HandoffTxPhaseType Bool])]
         cluster-quorum-telemetry: [(.cc Function. inputs: [ClusterQuorumFailoverCoordinatorType] outputs: [List])])))

(define-type (EmmuClusterQuorumFailoverFeatureContract @ Type.)
  identity: 'emmu/cluster-quorum-failover-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'cluster-quorum-failover)
         (let ((exports (.ref x 'cluster-quorum-failover)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature library
                         cluster-quorum-failover-caps
                         emmu-has-cluster-quorum-failover?
                         make-cluster-quorum-failover-coordinator
                         cluster-quorum-hash-id
                         cluster-quorum-acquire-lease!
                         cluster-quorum-step-circuit!
                         cluster-quorum-peer-allowed?
                         cluster-quorum-compute-tx-seal
                         cluster-quorum-verify-tx-seal
                         cluster-quorum-step-tx!
                         cluster-quorum-telemetry))
                (eq? (.ref exports 'feature) 'cluster-quorum-failover)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/emmu-kv/features/cluster-quorum-failover/interface)
                (procedure? (.ref exports 'cluster-quorum-failover-caps))
                (procedure? (.ref exports 'emmu-has-cluster-quorum-failover?))
                (procedure? (.ref exports 'make-cluster-quorum-failover-coordinator))
                (procedure? (.ref exports 'cluster-quorum-hash-id))
                (procedure? (.ref exports 'cluster-quorum-acquire-lease!))
                (procedure? (.ref exports 'cluster-quorum-step-circuit!))
                (procedure? (.ref exports 'cluster-quorum-peer-allowed?))
                (procedure? (.ref exports 'cluster-quorum-compute-tx-seal))
                (procedure? (.ref exports 'cluster-quorum-verify-tx-seal))
                (procedure? (.ref exports 'cluster-quorum-step-tx!))
                (procedure? (.ref exports 'cluster-quorum-telemetry)))))))
