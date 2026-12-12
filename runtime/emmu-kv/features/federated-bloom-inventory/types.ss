;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +federated-bloom-inventory)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
                 federated-bloom-inventory-mesh?))

(export FederatedBloomInventoryMeshType
        BloomGossipStatusType
        PrewarmActionType
        PrefixDiscoveryMatchType
        FederatedBloomInventoryExportsType
        EmmuFederatedBloomInventoryFeatureContract)

(define-type (FederatedBloomInventoryMeshType @ Type.)
  identity: 'emmu/federated-bloom-inventory-mesh
  .element?: federated-bloom-inventory-mesh?)

(define-type (BloomGossipStatusType @ Type.)
  identity: 'emmu/bloom-gossip-status
  .element?: (lambda (x)
               (and (memq x '(admitted
                              zero-tenant
                              invalid-bounds
                              tampered-seal
                              stale-epoch
                              expired-ttl)) #t)))

(define-type (PrewarmActionType @ Type.)
  identity: 'emmu/prewarm-action
  .element?: (lambda (x)
               (and (memq x '(prewarm
                              skip-already-warm
                              skip-cold
                              zero-tenant
                              invalid-bounds
                              target-unavailable
                              reserve-headroom)) #t)))

(define-type (PrefixDiscoveryMatchType @ Type.)
  identity: 'emmu/prefix-discovery-match
  .element?: (lambda (x)
               (and (memq x '(warm-candidate
                              warm-unavailable
                              cold-miss)) #t)))

(define-type FederatedBloomInventoryExportsType
  (.cc (Record
         feature: [(Exactly 'federated-bloom-inventory)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/federated-bloom-inventory/interface)]
         substrate-federated-bloom-capabilities: [(.cc Function. inputs: [] outputs: [Integer])]
         substrate-has-federated-bloom-inventory?: [(.cc Function. inputs: [] outputs: [Bool])]
         emmu-bloom-empty-hex: [(.cc Function. inputs: [] outputs: [String])]
         emmu-bloom-insert-prefix: [(.cc Function. inputs: [String Integer Integer] outputs: [String])]
         emmu-bloom-contains-prefix?: [(.cc Function. inputs: [String Integer Integer] outputs: [Bool])]
         emmu-bloom-merge-or: [(.cc Function. inputs: [String String] outputs: [String])]
         emmu-bloom-overlap-bits: [(.cc Function. inputs: [String String] outputs: [Integer])]
         emmu-bloom-popcount-bits: [(.cc Function. inputs: [String] outputs: [Integer])]
         compute-emmu-gossip-seal: [(.cc Function. inputs: [String String Integer Integer Integer Integer Integer String] outputs: [String])]
         verify-emmu-gossip-seal?: [(.cc Function. inputs: [String String Integer Integer Integer Integer Integer String String] outputs: [Bool])]
         emmu-admit-gossip-digest: [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer Integer Bool String String] outputs: [List])]
         emmu-plan-replica-prewarm: [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer Integer Bool Bool Bool] outputs: [List])]
         make-federated-bloom-inventory-mesh: [(.cc Function. inputs: [String] outputs: [FederatedBloomInventoryMeshType])]
         federated-bloom-mesh-register-local-prefix!: [(.cc Function. inputs: [FederatedBloomInventoryMeshType Integer Integer Integer] outputs: [List])]
         federated-bloom-mesh-local-digest: [(.cc Function. inputs: [FederatedBloomInventoryMeshType Integer] outputs: [List])]
         federated-bloom-mesh-ingest-gossip!: [(.cc Function. inputs: [FederatedBloomInventoryMeshType String Integer Integer Integer Integer Integer Integer String String] outputs: [List])]
         federated-bloom-mesh-discover-peers: [(.cc Function. inputs: [FederatedBloomInventoryMeshType Integer Integer Integer] outputs: [List])]
         federated-bloom-mesh-plan-prewarm!: [(.cc Function. inputs: [FederatedBloomInventoryMeshType Integer String Integer Integer Integer Integer Integer Integer Integer Integer] outputs: [List])]
         federated-bloom-mesh-commit-replica-prefix!: [(.cc Function. inputs: [FederatedBloomInventoryMeshType Integer Integer Integer Integer] outputs: [List])]
         federated-bloom-mesh-telemetry: [(.cc Function. inputs: [FederatedBloomInventoryMeshType] outputs: [List])])))

(define-type (EmmuFederatedBloomInventoryFeatureContract @ Type.)
  identity: 'emmu/federated-bloom-inventory-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'federated-bloom-inventory)
         (let ((exports (.ref x 'federated-bloom-inventory)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature
                         library
                         substrate-federated-bloom-capabilities
                         substrate-has-federated-bloom-inventory?
                         emmu-bloom-empty-hex
                         emmu-bloom-insert-prefix
                         emmu-bloom-contains-prefix?
                         emmu-bloom-merge-or
                         emmu-bloom-overlap-bits
                         emmu-bloom-popcount-bits
                         compute-emmu-gossip-seal
                         verify-emmu-gossip-seal?
                         emmu-admit-gossip-digest
                         emmu-plan-replica-prewarm
                         make-federated-bloom-inventory-mesh
                         federated-bloom-mesh-register-local-prefix!
                         federated-bloom-mesh-local-digest
                         federated-bloom-mesh-ingest-gossip!
                         federated-bloom-mesh-discover-peers
                         federated-bloom-mesh-plan-prewarm!
                         federated-bloom-mesh-commit-replica-prefix!
                         federated-bloom-mesh-telemetry))
                (eq? (.ref exports 'feature) 'federated-bloom-inventory)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/emmu-kv/features/federated-bloom-inventory/interface)
                (procedure? (.ref exports 'substrate-federated-bloom-capabilities))
                (procedure? (.ref exports 'substrate-has-federated-bloom-inventory?))
                (procedure? (.ref exports 'emmu-bloom-empty-hex))
                (procedure? (.ref exports 'emmu-bloom-insert-prefix))
                (procedure? (.ref exports 'emmu-bloom-contains-prefix?))
                (procedure? (.ref exports 'emmu-bloom-merge-or))
                (procedure? (.ref exports 'emmu-bloom-overlap-bits))
                (procedure? (.ref exports 'emmu-bloom-popcount-bits))
                (procedure? (.ref exports 'compute-emmu-gossip-seal))
                (procedure? (.ref exports 'verify-emmu-gossip-seal?))
                (procedure? (.ref exports 'emmu-admit-gossip-digest))
                (procedure? (.ref exports 'emmu-plan-replica-prewarm))
                (procedure? (.ref exports 'make-federated-bloom-inventory-mesh))
                (procedure? (.ref exports 'federated-bloom-mesh-register-local-prefix!))
                (procedure? (.ref exports 'federated-bloom-mesh-local-digest))
                (procedure? (.ref exports 'federated-bloom-mesh-ingest-gossip!))
                (procedure? (.ref exports 'federated-bloom-mesh-discover-peers))
                (procedure? (.ref exports 'federated-bloom-mesh-plan-prewarm!))
                (procedure? (.ref exports 'federated-bloom-mesh-commit-replica-prefix!))
                (procedure? (.ref exports 'federated-bloom-mesh-telemetry)))))))
