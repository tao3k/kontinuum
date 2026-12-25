;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority EMMU Federated Fabric Coordinator
;;; (`runtime/emmu-kv/federated-fabric.ss`).
;;;
;;; Completes total zero-raw-mutex convergence across the entire `runtime/` tree
;;; directly on native Gerbil Actor and `:std/sync` under Yuanxu Feature
;;; `(emmu +federated-fabric)`: wait-free atomic capability caching, exact-once
;;; atomic COW reclaim latches with valid-tier accounting, no-follow bounded
;;; durable checkpoint I/O with monotonic live-session caching, deduplicated
;;; peer evacuation with tenant-bound monotonic stream registration and flat
;;; depth-one audit locking, tenant-isolated Bloom digests with future-skew TTL
;;; rejection and monotonic bridge sessions, and exact-once atomic silicon lease
;;; release with parked checkpoint rollback and locked capacity enforcement.
;;; Strictly `RUNTIME_IMPORTS_SERVER=0`, zero C/FFI imports, zero `Any`.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric)

(export EmmuFederatedFabricCoordinator.
        federated-fabric-regime-guarded?
        federated-fabric-active-caps
        federated-fabric-boundary-admissible?
        federated-fabric-make-checkpoint-store
        federated-fabric-make-reconciler
        federated-fabric-make-topology-governor
        federated-fabric-make-bloom-mesh
        federated-fabric-make-protocol-bridge
        federated-fabric-make-silicon-bank
        federated-fabric-make-wave-registry
        federated-fabric-make-streaming-registry)

;; Both serving regimes enforce flat owned-mutex guards and wait-free atomic latches.
(def (federated-fabric-regime-guarded? (regime-sym : :symbol)) => :boolean
  (or (eq? regime-sym 'cold-novelty)
      (eq? regime-sym 'recurrent-barrier)))

;; Wait-free acquire/release capability manifest read & boundary admission.
(def (federated-fabric-active-caps) => substrate-caps
  (active-substrate-caps))

(def (federated-fabric-boundary-admissible?) => :boolean
  (substrate-framework-boundary-admissible?))

;; Federated fabric constructors delegating to hardened single-authority modules.
(def (federated-fabric-make-checkpoint-store (store-dir : :string))
  (make-durable-checkpoint-store store-dir))

(def (federated-fabric-make-reconciler (node-id : :string)
                                       audit-controller: (audit-ctrl #f))
  (make-federated-quorum-reconciler node-id audit-controller: audit-ctrl))

(def (federated-fabric-make-topology-governor (cluster-id : :string)
                                              audit-ctrl: (audit-ctrl #f))
  (make-topology-governor-coordinator cluster-id audit-ctrl: audit-ctrl))

(def (federated-fabric-make-bloom-mesh (node-id : :string)
                                       cluster-id: (cluster-id "kontinuum-cluster")
                                       audit-controller: (audit-ctrl #f))
  (make-federated-bloom-inventory-mesh
    node-id cluster-id: cluster-id audit-controller: audit-ctrl))

(def (federated-fabric-make-protocol-bridge (node-id : :string := "kontinuum-emmu-node")
                                            max-protocols: (max-protocols 64))
  (make-distributed-protocol-bridge node-id max-protocols: max-protocols))

(def (federated-fabric-make-silicon-bank max-slots: (max-slots +rsb-default-max-slots+)
                                         open-pair-fn: (open-fn #f)
                                         close-pair-fn: (close-fn #f)
                                         clock-fn: (clock-fn #f))
  (make-dual-silicon-bank
    max-slots: max-slots open-pair-fn: open-fn close-pair-fn: close-fn clock-fn: clock-fn))

(def (federated-fabric-make-wave-registry max-parked: (max-parked +rsb-default-max-parked+))
  (make-resumable-wave-registry max-parked: max-parked))

(def (federated-fabric-make-streaming-registry max-sessions: (max-sessions +ssf-default-max-sessions+))
  (make-streaming-silicon-fabric-registry max-sessions: max-sessions))

;;; =========================================================================
;;; Tracked CLOS-MOP Single-Authority EMMU Federated Fabric Coordinator
;;; =========================================================================

(.def (EmmuFederatedFabricCoordinator. self [AlgorithmEngineBase.])
  feature-name:                     'emmu-single-authority-federated-fabric
  implementation-name:              'emmu-native-sync-federated-fabric
  zero-ulp-exact?:                  #t
  regime-guarded?:                  federated-fabric-regime-guarded?
  active-caps:                      federated-fabric-active-caps
  boundary-admissible?:             federated-fabric-boundary-admissible?
  make-checkpoint-store:            federated-fabric-make-checkpoint-store
  read-checkpoint-file:             dsc-read-file-string
  write-checkpoint-atomic!:         dsc-write-atomic-string!
  persist-checkpoint!:              persist-durable-checkpoint!
  recover-checkpoint!:              recover-durable-checkpoint!
  make-reconciler:                  federated-fabric-make-reconciler
  plan-evacuation!:                 federated-reconciler-plan-evacuation!
  register-stream!:                 federated-reconciler-register-stream!
  append-stream-chunk!:             federated-reconciler-append-stream-chunk!
  make-topology-governor:           federated-fabric-make-topology-governor
  plan-sla-evacuation!:             topology-governor-plan-sla-evacuation!
  evaluate-rebalance!:              topology-governor-evaluate-rebalance!
  make-bloom-mesh:                  federated-fabric-make-bloom-mesh
  register-local-prefix!:           federated-bloom-mesh-register-local-prefix!
  local-digest:                     federated-bloom-mesh-local-digest
  admit-gossip-digest:              emmu-admit-gossip-digest
  make-protocol-bridge:             federated-fabric-make-protocol-bridge
  register-bridge-session!:         distributed-protocol-bridge-register-session!
  probe-affinity!:                  distributed-protocol-bridge-probe-affinity!
  make-silicon-bank:                federated-fabric-make-silicon-bank
  acquire-silicon-lease!:           dual-silicon-bank-acquire!
  release-silicon-lease!:           dual-silicon-bank-release!
  make-wave-registry:               federated-fabric-make-wave-registry
  park-pressure-wave!:              park-pressure-wave!
  resume-parked-wave!:              resume-parked-silicon-wave!
  make-streaming-registry:          federated-fabric-make-streaming-registry
  start-streaming-wave!:            start-streaming-silicon-wave!
  resume-streaming-wave!:           resume-streaming-silicon-wave!)

(defmethod/tracked (engine-contract-admissible?
                     (coord (prototype EmmuFederatedFabricCoordinator.))
                     ctx)
  (qualifier contract-and)
  (let* ((bank-pair (and (list? ctx) (assq 'silicon-bank ctx)))
         (bank      (and bank-pair (cdr bank-pair))))
    (and (substrate-framework-boundary-admissible?)
         (or (not bank) (DualSiliconBank? bank)))))

(defmethod/tracked (engine-capabilities (coord (prototype EmmuFederatedFabricCoordinator.)))
  (qualifier policy-append)
  '(zero-raw-mutex-entire-runtime-tree
    wait-free-atomic-capability-manifest-cache
    exact-once-atomic-cow-reclaim-latch
    no-follow-bounded-durable-checkpoint-io
    monotonic-live-session-checkpoint-cache
    fail-closed-dedup-peer-evacuation-planner
    tenant-bound-monotonic-stream-and-bridge-registration
    flat-depth-one-audit-lock-discipline
    tenant-isolated-bloom-digests-and-future-skew-ttl-guard
    exact-once-atomic-silicon-lease-and-acquire-failure-rollback))

(defmethod/tracked (engine-specialize
                     (coord (prototype EmmuFederatedFabricCoordinator.))
                     (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'strict-single-authority-federated-fabric)
        (cons 'regime-key 'cold-novelty)
        (cons 'require-owned-mutex-guards? #t)
        (cons 'wait-free-capability-cache? #t)
        (cons 'exact-once-cow-reclaim-latch? #t)
        (cons 'tenant-isolated-bloom-digest? #t)
        (cons 'flat-audit-lock-depth? #t)))

(defmethod/tracked (engine-specialize
                     (coord (prototype EmmuFederatedFabricCoordinator.))
                     (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'low-latency-atomic-federated-fabric)
        (cons 'regime-key 'recurrent-barrier)
        (cons 'require-owned-mutex-guards? #t)
        (cons 'wait-free-capability-cache? #t)
        (cons 'exact-once-cow-reclaim-latch? #t)
        (cons 'tenant-isolated-bloom-digest? #t)
        (cons 'flat-audit-lock-depth? #t)))
