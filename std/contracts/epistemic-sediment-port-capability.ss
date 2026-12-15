;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 13 — Storage-Neutral Epistemic Sedimentation & Disposable
;;; Physical `EMUU-KV` Accelerator Capability Protocols
;;; (`std/contracts/epistemic-sediment-port-capability.ss`).
;;;
;;; Architectural Guarantees (Zero Second-SSOT, Zero Upward Imports):
;;;   1. `EpistemicSedimentPortCap.` defines the thin, storage-neutral boundary
;;;      between Kontinuum and infinite-horizon physical data planes such as
;;;      `tao3k/mrr-data` (Arrow IPC + Apache GraphAr Parquet + CIDv1/CARv1 +
;;;      Kache/OpenDAL S3) + rebuildable downstream DuckDB/DuckPGQ views.
;;;   2. `RemoteEmmuKvSlabPortCap.` defines the strictly disposable, zero-authority
;;;      remote physical `EMUU-KV` tensor-accelerator port (model-bound keys
;;;      `(model-digest, kv-dtype, h-spine, domain-tag)`), superseding flat
;;;      token-prefix KV caches without ever leaking semantic authority.
;;;   3. Wait-free atomic CAS active-port boxes + dynamic scoped overrides;
;;;      ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO silent catches.
;;;
;;; Formal Proofs: `EpistemicSedimentationAndGraphArSafety.lean` (`SD-1a..6b`,
;;;   `[RED-NEG-SD-1..6]`) + `IcsEpistemicSedimentGraphArSpec.lean` (8/8 PASS).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Symbol)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  EpistemicSedimentPortContract
  EpistemicSedimentPortCap.
  make-epistemic-sediment-port-capability
  epistemic-sediment-port-capability?
  register-epistemic-sediment-port-capability!
  clear-epistemic-sediment-port-capability!
  active-epistemic-sediment-port-capability
  with-epistemic-sediment-port-capability
  RemoteEmmuKvSlabPortContract
  RemoteEmmuKvSlabPortCap.
  make-remote-emmu-kv-slab-port-capability
  remote-emmu-kv-slab-port-capability?
  register-remote-emmu-kv-slab-port-capability!
  clear-remote-emmu-kv-slab-port-capability!
  active-remote-emmu-kv-slab-port-capability
  with-remote-emmu-kv-slab-port-capability)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Infinite-Horizon Semantic Sedimentation Port (`tao3k/mrr-data` Aligned)
;; ============================================================================

(define-type EpistemicSedimentPortContract
  (.mix (Record port-id:             [Symbol]
                publish-snapshot!:   [ProcedureType]
                restore-snapshot:    [ProcedureType]
                query-graphar-src:   [ProcedureType]
                read-defeat-closure: [ProcedureType])
        CapabilitySliceContract))

(.def (EpistemicSedimentPortCap. self [CapabilitySliceBase.])
  feature-name: 'epistemic-sediment-port-capability
  slice-name:   'runtime.epistemic-sedimentation-port
  .contract:    EpistemicSedimentPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype EpistemicSedimentPortCap.)))
      (qualifier policy-append)
      '(epistemic-sediment-port
        zero-second-ssot
        content-addressed-immutable-snapshots
        mrr-data-graphar-contract-aligned
        anti-ttl-infinite-horizon))))

(def %sediment-port-box (make-atomic-box #f))
(def %sediment-port-override (make-parameter #f))

(def (make-epistemic-sediment-port-capability
       (id : :symbol)
       publish-snapshot-fn
       restore-snapshot-fn
       query-graphar-src-fn
       read-defeat-closure-fn)
  (unless (symbol? id)
    (error "make-epistemic-sediment-port-capability: expected symbol id" id))
  (unless (and (procedure? publish-snapshot-fn)
               (procedure? restore-snapshot-fn)
               (procedure? query-graphar-src-fn)
               (procedure? read-defeat-closure-fn))
    (error "make-epistemic-sediment-port-capability: expected procedure handlers"))
  (let ((cap (.mix (.o provider-id:         id
                       port-id:             id
                       registered?:         #t
                       publish-snapshot!:   publish-snapshot-fn
                       restore-snapshot:    restore-snapshot-fn
                       query-graphar-src:   query-graphar-src-fn
                       read-defeat-closure: read-defeat-closure-fn)
                   EpistemicSedimentPortCap.)))
    (.call cap .validate!)
    cap))

(def (epistemic-sediment-port-capability? x) => :boolean
  (if (capability-slice-instance? x EpistemicSedimentPortCap.) #t #f))

(def (register-epistemic-sediment-port-capability! cap)
  (unless (and (epistemic-sediment-port-capability? cap)
               (engine-contract-admissible? cap 'register))
    (error "register-epistemic-sediment-port-capability!: invalid EpistemicSedimentPortCap." cap))
  (atomic-box-set! %sediment-port-box cap (memory-order release))
  cap)

(def (clear-epistemic-sediment-port-capability!) => :void
  (atomic-box-set! %sediment-port-box #f (memory-order release))
  (void))

(def (active-epistemic-sediment-port-capability)
  (let ((ov (%sediment-port-override)))
    (if (epistemic-sediment-port-capability? ov)
      ov
      (atomic-box-ref %sediment-port-box (memory-order acquire)))))

(def (with-epistemic-sediment-port-capability cap thunk)
  (unless (or (not cap) (epistemic-sediment-port-capability? cap))
    (error "with-epistemic-sediment-port-capability: invalid cap" cap))
  (parameterize ((%sediment-port-override cap))
    (thunk)))

;; ============================================================================
;; 2. Disposable Physical `EMUU-KV` Tensor-Accelerator Port (Zero Authority)
;; ============================================================================

(define-type RemoteEmmuKvSlabPortContract
  (.mix (Record port-id:    [Symbol]
                put-slab!:  [ProcedureType]
                get-slab:   [ProcedureType]
                evict-slab!: [ProcedureType]
                slab-stats: [ProcedureType])
        CapabilitySliceContract))

(.def (RemoteEmmuKvSlabPortCap. self [CapabilitySliceBase.])
  feature-name: 'remote-emmu-kv-slab-port-capability
  slice-name:   'runtime.remote-emmu-kv-accelerator-port
  .contract:    RemoteEmmuKvSlabPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype RemoteEmmuKvSlabPortCap.)))
      (qualifier policy-append)
      '(remote-emmu-kv-slab-accelerator
        disposable-zero-semantic-authority
        model-digest-fenced
        kache-s3-compatible-content-protocol))))

(def %remote-kv-port-box (make-atomic-box #f))
(def %remote-kv-port-override (make-parameter #f))

(def (make-remote-emmu-kv-slab-port-capability
       (id : :symbol)
       put-slab-fn
       get-slab-fn
       evict-slab-fn
       slab-stats-fn)
  (unless (symbol? id)
    (error "make-remote-emmu-kv-slab-port-capability: expected symbol id" id))
  (unless (and (procedure? put-slab-fn)
               (procedure? get-slab-fn)
               (procedure? evict-slab-fn)
               (procedure? slab-stats-fn))
    (error "make-remote-emmu-kv-slab-port-capability: expected procedure handlers"))
  (let ((cap (.mix (.o provider-id: id
                       port-id:     id
                       registered?: #t
                       put-slab!:   put-slab-fn
                       get-slab:    get-slab-fn
                       evict-slab!: evict-slab-fn
                       slab-stats:  slab-stats-fn)
                   RemoteEmmuKvSlabPortCap.)))
    (.call cap .validate!)
    cap))

(def (remote-emmu-kv-slab-port-capability? x) => :boolean
  (if (capability-slice-instance? x RemoteEmmuKvSlabPortCap.) #t #f))

(def (register-remote-emmu-kv-slab-port-capability! cap)
  (unless (and (remote-emmu-kv-slab-port-capability? cap)
               (engine-contract-admissible? cap 'register))
    (error "register-remote-emmu-kv-slab-port-capability!: invalid RemoteEmmuKvSlabPortCap." cap))
  (atomic-box-set! %remote-kv-port-box cap (memory-order release))
  cap)

(def (clear-remote-emmu-kv-slab-port-capability!) => :void
  (atomic-box-set! %remote-kv-port-box #f (memory-order release))
  (void))

(def (active-remote-emmu-kv-slab-port-capability)
  (let ((ov (%remote-kv-port-override)))
    (if (remote-emmu-kv-slab-port-capability? ov)
      ov
      (atomic-box-ref %remote-kv-port-box (memory-order acquire)))))

(def (with-remote-emmu-kv-slab-port-capability cap thunk)
  (unless (or (not cap) (remote-emmu-kv-slab-port-capability? cap))
    (error "with-remote-emmu-kv-slab-port-capability: invalid cap" cap))
  (parameterize ((%remote-kv-port-override cap))
    (thunk)))
