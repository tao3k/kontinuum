;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +distributed-protocol-bridge)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge
                 DistributedSessionAffinity?
                 DistributedProtocolBridge?))

(export DistributedSessionAffinityType
        DistributedProtocolBridgeType
        AffinityLocalityKindType
        AffinityActionKindType
        ProtocolNegotiationStatusType
        UnifiedControlOperationType
        DistributedProtocolBridgeExportsType
        EmmuDistributedProtocolBridgeFeatureContract)

(define-type (DistributedSessionAffinityType @ Type.)
  identity: 'emmu/distributed-session-affinity
  .element?: DistributedSessionAffinity?)

(define-type (DistributedProtocolBridgeType @ Type.)
  identity: 'emmu/distributed-protocol-bridge
  .element?: DistributedProtocolBridge?)

(define-type (AffinityLocalityKindType @ Type.)
  identity: 'emmu/affinity-locality-kind
  .element?: (lambda (x)
               (and (memq x '(cold-miss
                              hot-emmu-resident
                              cross-model-spectral-bridge
                              draining-unavailable
                              quota-saturated)) #t)))

(define-type (AffinityActionKindType @ Type.)
  identity: 'emmu/affinity-action-kind
  .element?: (lambda (x)
               (and (memq x '(route-any
                              route-local
                              route-local-spectral-bridge
                              route-other-draining
                              route-other-quota)) #t)))

(define-type (ProtocolNegotiationStatusType @ Type.)
  identity: 'emmu/protocol-negotiation-status
  .element?: (lambda (x)
               (and (memq x '(admitted
                              rejected-tenant
                              rejected-protocol
                              rejected-operation
                              rejected-draining
                              rejected-quota
                              rejected-caps)) #t)))

(define-type (UnifiedControlOperationType @ Type.)
  identity: 'emmu/unified-control-operation
  .element?: (lambda (x)
               (and (memq x '(checkpoint-telemetry
                              drain-handoff
                              quota-admit
                              audit-verify
                              policy-telemetry
                              policy-reload
                              session-register)) #t)))

(define-type DistributedProtocolBridgeExportsType
  (.cc (Record
         feature: [(Exactly 'distributed-protocol-bridge)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/distributed-protocol-bridge/interface)]
         distributed-protocol-bridge-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-distributed-protocol-bridge?: [(.cc Function. inputs: [] outputs: [Bool])]
         make-distributed-protocol-bridge: [(.cc Function. inputs: [String] outputs: [DistributedProtocolBridgeType])]
         distributed-protocol-bridge-set-node-id!: [(.cc Function. inputs: [DistributedProtocolBridgeType String] outputs: [String])]
         distributed-protocol-bridge-register-session!: [(.cc Function. inputs: [DistributedProtocolBridgeType String Integer String] outputs: [DistributedSessionAffinityType])]
         distributed-protocol-bridge-compute-fingerprint: [(.cc Function. inputs: [Integer Integer Integer String] outputs: [String])]
         distributed-protocol-bridge-probe-affinity!: [(.cc Function. inputs: [DistributedProtocolBridgeType Integer String] outputs: [List])]
         distributed-protocol-bridge-negotiate!: [(.cc Function. inputs: [DistributedProtocolBridgeType Integer Bool UnifiedControlOperationType] outputs: [List])]
         distributed-protocol-bridge-validate-extension!: [(.cc Function. inputs: [DistributedProtocolBridgeType Integer Bool Bool Bool Bool Integer] outputs: [List])]
         distributed-protocol-bridge-telemetry: [(.cc Function. inputs: [DistributedProtocolBridgeType] outputs: [List])])))

(define-type (EmmuDistributedProtocolBridgeFeatureContract @ Type.)
  identity: 'emmu/distributed-protocol-bridge-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'distributed-protocol-bridge)
         (let ((exports (.ref x 'distributed-protocol-bridge)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature library
                         distributed-protocol-bridge-caps
                         emmu-has-distributed-protocol-bridge?
                         make-distributed-protocol-bridge
                         distributed-protocol-bridge-set-node-id!
                         distributed-protocol-bridge-register-session!
                         distributed-protocol-bridge-compute-fingerprint
                         distributed-protocol-bridge-probe-affinity!
                         distributed-protocol-bridge-negotiate!
                         distributed-protocol-bridge-validate-extension!
                         distributed-protocol-bridge-telemetry))
                (eq? (.ref exports 'feature) 'distributed-protocol-bridge)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/emmu-kv/features/distributed-protocol-bridge/interface)
                (procedure? (.ref exports 'distributed-protocol-bridge-caps))
                (procedure? (.ref exports 'emmu-has-distributed-protocol-bridge?))
                (procedure? (.ref exports 'make-distributed-protocol-bridge))
                (procedure? (.ref exports 'distributed-protocol-bridge-set-node-id!))
                (procedure? (.ref exports 'distributed-protocol-bridge-register-session!))
                (procedure? (.ref exports 'distributed-protocol-bridge-compute-fingerprint))
                (procedure? (.ref exports 'distributed-protocol-bridge-probe-affinity!))
                (procedure? (.ref exports 'distributed-protocol-bridge-negotiate!))
                (procedure? (.ref exports 'distributed-protocol-bridge-validate-extension!))
                (procedure? (.ref exports 'distributed-protocol-bridge-telemetry)))))))
