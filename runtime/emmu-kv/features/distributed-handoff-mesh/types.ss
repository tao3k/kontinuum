;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +distributed-handoff-mesh)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
                 DistributedHandoffEnvelope?
                 DistributedHandoffMesh?))

(export DistributedHandoffEnvelopeType
        DistributedHandoffMeshType
        HandoffPhaseKindType
        HandoffRejectReasonType
        FailoverRouteKindType
        DistributedHandoffMeshExportsType
        EmmuDistributedHandoffMeshFeatureContract)

(define-type (DistributedHandoffEnvelopeType @ Type.)
  identity: 'emmu/distributed-handoff-envelope
  .element?: DistributedHandoffEnvelope?)

(define-type (DistributedHandoffMeshType @ Type.)
  identity: 'emmu/distributed-handoff-mesh
  .element?: DistributedHandoffMesh?)

(define-type (HandoffPhaseKindType @ Type.)
  identity: 'emmu/handoff-phase-kind
  .element?: (lambda (x)
               (and (memq x '(rejected
                              exported
                              accepted
                              peer-selected)) #t)))

(define-type (HandoffRejectReasonType @ Type.)
  identity: 'emmu/handoff-reject-reason
  .element?: (lambda (x)
               (and (memq x '(ok
                              invalid-tenant
                              invalid-node
                              self-handoff
                              not-owned
                              invalid-epoch
                              stale-epoch
                              epoch-overflow
                              hop-loop-detected
                              envelope-seal-tampered
                              ticket-seal-invalid
                              target-unavailable
                              quota-exceeded
                              no-healthy-peer)) #t)))

(define-type (FailoverRouteKindType @ Type.)
  identity: 'emmu/failover-route-kind
  .element?: (lambda (x)
               (and (memq x '(primary-local
                              failover-peer
                              draining-relinquish
                              unavailable-exhausted)) #t)))

(define-type DistributedHandoffMeshExportsType
  (.cc (Record
         feature: [(Exactly 'distributed-handoff-mesh)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/distributed-handoff-mesh/interface)]
         distributed-handoff-mesh-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-distributed-handoff-mesh?: [(.cc Function. inputs: [] outputs: [Bool])]
         make-distributed-handoff-mesh: [(.cc Function. inputs: [String] outputs: [DistributedHandoffMeshType])]
         distributed-handoff-mesh-node-hash: [(.cc Function. inputs: [String] outputs: [Integer])]
         distributed-handoff-mesh-register-owned!: [(.cc Function. inputs: [DistributedHandoffMeshType String Integer] outputs: [Integer])]
         distributed-handoff-mesh-session-epoch: [(.cc Function. inputs: [DistributedHandoffMeshType String] outputs: [Integer])]
         distributed-handoff-mesh-export!: [(.cc Function. inputs: [DistributedHandoffMeshType String Integer String] outputs: [Bool Integer HandoffRejectReasonType])]
         distributed-handoff-mesh-accept!: [(.cc Function. inputs: [DistributedHandoffMeshType String Integer String Integer Integer Integer Integer String String] outputs: [Bool Integer HandoffRejectReasonType Integer])]
         distributed-handoff-mesh-select-peer!: [(.cc Function. inputs: [DistributedHandoffMeshType Integer String List] outputs: [Bool Integer HandoffRejectReasonType])]
         distributed-handoff-mesh-telemetry: [(.cc Function. inputs: [DistributedHandoffMeshType] outputs: [List])])))

(define-type (EmmuDistributedHandoffMeshFeatureContract @ Type.)
  identity: 'emmu/distributed-handoff-mesh-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'distributed-handoff-mesh)
         (let ((exports (.ref x 'distributed-handoff-mesh)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature library
                         distributed-handoff-mesh-caps
                         emmu-has-distributed-handoff-mesh?
                         make-distributed-handoff-mesh
                         distributed-handoff-mesh-node-hash
                         distributed-handoff-mesh-register-owned!
                         distributed-handoff-mesh-session-epoch
                         distributed-handoff-mesh-export!
                         distributed-handoff-mesh-accept!
                         distributed-handoff-mesh-select-peer!
                         distributed-handoff-mesh-telemetry))
                (eq? (.ref exports 'feature) 'distributed-handoff-mesh)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/emmu-kv/features/distributed-handoff-mesh/interface)
                (procedure? (.ref exports 'distributed-handoff-mesh-caps))
                (procedure? (.ref exports 'emmu-has-distributed-handoff-mesh?))
                (procedure? (.ref exports 'make-distributed-handoff-mesh))
                (procedure? (.ref exports 'distributed-handoff-mesh-node-hash))
                (procedure? (.ref exports 'distributed-handoff-mesh-register-owned!))
                (procedure? (.ref exports 'distributed-handoff-mesh-session-epoch))
                (procedure? (.ref exports 'distributed-handoff-mesh-export!))
                (procedure? (.ref exports 'distributed-handoff-mesh-accept!))
                (procedure? (.ref exports 'distributed-handoff-mesh-select-peer!))
                (procedure? (.ref exports 'distributed-handoff-mesh-telemetry)))))))
