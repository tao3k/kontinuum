;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: tao3k/kontinuum/server/emmu-kv-tiering-plane/emmu-kv-server-plane
;;; Feature:   ServerEmmuKvProjection
;;;
;;; Canonical POO projection of `runtime/emmu-kv/` into `server/emmu-kv-tiering-plane/`.
;;;
;;; Composes all five authoritative `runtime/emmu-kv` Yuanxu POO feature scopes
;;; (`kv-planner`, `dram-residency`, `strata-residency`, `fabric-session`,
;;; `mesh-serving-sync-governor`) together with `DelcGraphKvBase.` /
;;; `DelcSplitMerkleHybridPolicy.` and `EmmuKvCausalGovernedTree.` into a single,
;;; incrementally extensible server KV prototype hierarchy:
;;;
;;;   ServerEmmuKvPlaneBase.            (@ [DelcSplitMerkleHybridPolicy.])
;;;     ├── ServerEmmuKvGraphPlane.     (lock-free graph KV session adapter)
;;;     ├── ServerEmmuKvStrataPlane.    (zero-mutex MoE strata residency + actor lookahead)
;;;     └── ServerEmmuKvTierResidencyPlane. (HBM<->DRAM<->Disk residency & policy)
;;;           └── ServerEmmuKvPlane.    (unified server KV facade)
;;;
;;; Callers specialize policies incrementally via `server-emmu-kv-plane-with-policy`
;;; (POO `.+` composition with `DelcSymbolicEscapePolicy.` or
;;; `DelcSuperpositionJtmsPolicy.`) with zero mutexes and zero duplicated logic.

(import (only-in :clan/poo/object .def .o .@ .call .+ .slot? object?)
        (only-in :clan/poo/type define-type Record Symbol Bool element?)
        :tao3k/kontinuum/runtime/emmu-kv/objects
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/kv-planner/interface Feature)
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/dram-residency/interface Feature)
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/strata-residency/interface Feature)
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/fabric-session/interface Feature)
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/mesh-serving-sync-governor/interface Feature)
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/policy)

(export ServerEmmuKvPlaneContract
        ServerEmmuKvComposedScope
        ServerEmmuKvPlaneBase.
        ServerEmmuKvGraphPlane.
        ServerEmmuKvStrataPlane.
        ServerEmmuKvTierResidencyPlane.
        ServerEmmuKvPlane.
        server-emmu-kv-plane-with-policy
        server-emmu-kv-plane-valid?)

(define-type ServerEmmuKvPlaneContract
  (Record
   plane-id:              [Symbol]
   kv-authority:          [Symbol]
   uses-1d-radix-prefix?: [Bool]
   split-merkle-h-spine?: [Bool]
   zero-mutex-plane?:     [Bool]))

;; Composed POO scope assembling all five authoritative `runtime/emmu-kv` features.
(def ServerEmmuKvComposedScope
  (EnableEmmuKvMeshServingSync
    (EnableEmmuKvFabricSession
      (EnableEmmuKvStrataResidency
        (EnableEmmuKvDramResidency
          (EnableEmmuKvPlanner
            (.o (authority := 'emmu-kv)
                (tree-policy := EmmuKvCausalGovernedTree.)
                (graph-policy := DelcSplitMerkleHybridPolicy.))))))))

;; Base prototype inheriting DELC base policy slots directly from `runtime/emmu-kv`.
(.def (ServerEmmuKvPlaneBase. self [DelcGraphKvBase.])
  plane-id:          'server-emmu-kv-plane
  kv-authority:      'emmu-kv
  zero-mutex-plane?: #t
  emmu-kv-scope:     ServerEmmuKvComposedScope
  tree-policy:       EmmuKvCausalGovernedTree.

  .feature-scope:
   (lambda (feat-sym)
     (let ((sc (.@ self emmu-kv-scope)))
       (if (.slot? sc feat-sym)
         (.@ sc feat-sym)
         (error "Unknown EMMU-KV feature on ServerEmmuKvPlane" feat-sym))))

  .default-scope:
   (lambda ((producer-key "1:0:1:16"))
     (default-kv-scope producer-key))

  .make-tree-state:
   (lambda ((max-seq #f))
     (.call (.@ self tree-policy) .make-state max-seq)))

;; Graph-KV session plane projected over `runtime/emmu-kv` DELC algebra + lock-free store.
(.def (ServerEmmuKvGraphPlane. self [ServerEmmuKvPlaneBase.])
  graph-plane-id: 'server-emmu-kv-graph

  .create-graph-store:
   (lambda ()
     (create-graph-kv-store))

  .compile-graph!:
   (lambda (store obj (epoch-id 1) (producer-key "1:0:1:16")
            (worker-healthy? #t) (retracted-facts '()))
     (graph-kv-compile-request! store obj epoch-id producer-key worker-healthy? retracted-facts))

  .graph-stats:
   (lambda (store)
     (graph-kv-store-stats store))

  .graph-clear!:
   (lambda (store)
     (graph-kv-store-clear! store)))

;; Sparse MoE strata residency plane projected over `(emmu-kv +strata-residency)`.
(.def (ServerEmmuKvStrataPlane. self [ServerEmmuKvPlaneBase.])
  strata-plane-id: 'server-emmu-kv-strata

  .strata-engine:
   (lambda ()
     (.@ (.@ self emmu-kv-scope) strata-residency strata-engine))

  .install-strata!:
   (lambda (n-layers n-routed-experts n-experts-per-tok (expert-bytes 4194304))
     (install-moe-strata-cache! n-layers n-routed-experts n-experts-per-tok expert-bytes))

  .shutdown-strata!:
   (lambda ()
     (shutdown-moe-strata-cache!))

  .ensure-default-strata!:
   (lambda (model (budget-mb 0) (floor-gov #f) (lazy-handle #f))
     (ensure-default-moe-strata! model budget-mb floor-gov lazy-handle))

  .strata-begin-wave!:
   (lambda (tbl seed (batch-tokens 1) (phase 'decode))
     (moe-strata-begin-wave! tbl seed batch-tokens phase))

  .strata-end-wave!:
   (lambda (tbl receipt (aborted? #f))
     (moe-strata-end-wave! tbl receipt aborted?))

  .strata-wave-step!:
   (lambda (layer active-count)
     (moe-strata-wave-step! layer active-count))

  .strata-reclaim-idle!:
   (lambda (tbl (model #f) (reg #f))
     (moe-strata-reclaim-idle! tbl model reg))

  .strata-shed-and-evict!:
   (lambda (take-mib)
     (moe-strata-shed-and-evict! take-mib))

  .strata-telemetry:
   (lambda ((model #f))
     (moe-strata-telemetry model)))

;; Tier residency & memory policy plane projected over `(emmu-kv +kv-planner)` & `+dram-residency`.
(.def (ServerEmmuKvTierResidencyPlane. self [ServerEmmuKvPlaneBase.])
  residency-plane-id: 'server-emmu-kv-residency
  memory-policy-engine: MemoryGovernorEngine.

  .kv-planner:
   (lambda ()
     (.@ (.@ self emmu-kv-scope) kv-planner))

  .dram-residency:
   (lambda ()
     (.@ (.@ self emmu-kv-scope) dram-residency))

  .hint-prefetch!:
   (lambda (st sid spine-hash (producer-key #f))
     (kv-tiering-hint-prefetch! st sid spine-hash producer-key))

  .drive-prefetches!:
   (lambda (st active)
     (drive-async-prefetches! st active))

  .offload-cold!:
   (lambda (st need-blocks)
     (offload-cold-kv-for-headroom! st need-blocks))

  .restore-to-hbm!:
   (lambda (st entry is-session? max-blks now)
     (restore-pinned-entry-to-hbm! st entry is-session? max-blks now))

  .admit-headroom!:
   (lambda (st req active now (active-wave-ms 15.0) (itl-budget-ms 55.0))
     (admit-headroom-check! st req active now active-wave-ms itl-budget-ms))

  .tiering-metrics:
   (lambda (st)
     (kv-tiering-metrics st))

  .disk-store-metrics:
   (lambda ()
     (kv-disk-store-metrics)))

;; Unified server KV facade composing the default DELC Split-Merkle policy with
;; all three EMMU-KV server projections under diamond-free C3 linearization.
(.def (ServerEmmuKvPlane. self [DelcSplitMerkleHybridPolicy.
                                ServerEmmuKvGraphPlane.
                                ServerEmmuKvStrataPlane.
                                ServerEmmuKvTierResidencyPlane.])
  plane-id: 'server-emmu-kv-plane)

;; Incremental POO specialization: compose any DELC or EMMU-KV policy override
;; (e.g., `DelcSplitMerkleHybridPolicy.`, `DelcSymbolicEscapePolicy.`,
;; `DelcSuperpositionJtmsPolicy.`) over the three server projections sharing
;; the single `DelcGraphKvBase.` root with guaranteed monotonic C3 linearization.
(def (server-emmu-kv-plane-with-policy (policy-override : :t))
  (.o (:: @ [policy-override
             ServerEmmuKvGraphPlane.
             ServerEmmuKvStrataPlane.
             ServerEmmuKvTierResidencyPlane.])))

(def (server-emmu-kv-plane-valid? (plane : :t := ServerEmmuKvPlane.)) => :boolean
  (and (object? plane)
       (element? ServerEmmuKvPlaneContract plane)
       (eq? (.@ plane kv-authority) 'emmu-kv)
       (not (.@ plane uses-1d-radix-prefix?))
       (and (.@ plane split-merkle-h-spine?) #t)
       (and (.@ plane zero-mutex-plane?) #t)))
