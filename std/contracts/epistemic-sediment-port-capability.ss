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
  epistemic-sediment-port-admissible?
  register-epistemic-sediment-port-capability!
  compare-and-register-epistemic-sediment-port!
  clear-epistemic-sediment-port-capability!
  active-epistemic-sediment-port-capability
  with-epistemic-sediment-port-capability
  RemoteEmmuKvSlabPortContract
  RemoteEmmuKvSlabPortCap.
  make-remote-emmu-kv-slab-port-capability
  remote-emmu-kv-slab-port-capability?
  remote-emmu-kv-slab-port-admissible?
  register-remote-emmu-kv-slab-port-capability!
  compare-and-register-remote-emmu-kv-slab-port!
  clear-remote-emmu-kv-slab-port-capability!
  active-remote-emmu-kv-slab-port-capability
  with-remote-emmu-kv-slab-port-capability)

(declare (block) (standard-bindings) (extended-bindings))

;; Unique private sentinel distinguishing "no dynamic override active" from an explicit
;; `#f` scoped disable (fixes global-box leakage under `(with-* #f thunk)` and enables
;; an O(1) zero-C4 `eq?` fast path in `active-*`).
(def %no-port-override (list 'no-port-override))

(def (%valid-port-id? id) => :boolean
  (if (and (symbol? id)
           (not (eq? id 'unregistered))
           (fx> (string-length (symbol->string id)) 0))
    #t #f))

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
(def %sediment-port-override (make-parameter %no-port-override))

(def (make-epistemic-sediment-port-capability
       (id : :symbol)
       publish-snapshot-fn
       restore-snapshot-fn
       query-graphar-src-fn
       read-defeat-closure-fn)
  (unless (%valid-port-id? id)
    (error "make-epistemic-sediment-port-capability: expected non-empty non-reserved symbol id" id))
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
    (materialize-capability-slice! cap)))

(def (epistemic-sediment-port-capability? x) => :boolean
  (if (capability-slice-instance? x EpistemicSedimentPortCap.) #t #f))

(def (epistemic-sediment-port-admissible? cap (ctx 'register)) => :boolean
  (if (and (epistemic-sediment-port-capability? cap)
           (engine-contract-admissible? cap ctx))
    #t #f))

(def (register-epistemic-sediment-port-capability! cap)
  (unless (epistemic-sediment-port-admissible? cap 'register)
    (error "register-epistemic-sediment-port-capability!: invalid EpistemicSedimentPortCap." cap))
  (materialize-capability-slice! cap)
  (atomic-box-set! %sediment-port-box cap (memory-order release))
  cap)

(def (compare-and-register-epistemic-sediment-port! expected-cap new-cap) => :boolean
  (unless (or (not expected-cap) (epistemic-sediment-port-capability? expected-cap))
    (error "compare-and-register-epistemic-sediment-port!: invalid expected-cap" expected-cap))
  (unless (epistemic-sediment-port-admissible? new-cap 'register)
    (error "compare-and-register-epistemic-sediment-port!: invalid new-cap" new-cap))
  (materialize-capability-slice! new-cap)
  (if (eq? (atomic-box-compare-and-swap!
             %sediment-port-box expected-cap new-cap (memory-order acquire-release))
           expected-cap)
    #t #f))

(def (clear-epistemic-sediment-port-capability!) => :void
  (atomic-box-set! %sediment-port-box #f (memory-order release))
  (void))

;; Wait-free O(1) zero-C4 active port lookup (`with-*` validates overrides once on scope entry).
(def (active-epistemic-sediment-port-capability)
  (let ((ov (%sediment-port-override)))
    (if (eq? ov %no-port-override)
      (atomic-box-ref %sediment-port-box (memory-order acquire))
      ov)))

(def (with-epistemic-sediment-port-capability cap thunk)
  (unless (procedure? thunk)
    (error "with-epistemic-sediment-port-capability: expected procedure thunk" thunk))
  (unless (or (not cap) (epistemic-sediment-port-admissible? cap 'scoped-override))
    (error "with-epistemic-sediment-port-capability: invalid cap" cap))
  (when cap (materialize-capability-slice! cap))
  (parameterize ((%sediment-port-override cap))
    (thunk)))

;; ============================================================================
;; 2. Disposable Physical `EMUU-KV` Tensor-Accelerator Port (Zero Authority)
;; ============================================================================

(define-type RemoteEmmuKvSlabPortContract
  (.mix (Record port-id:     [Symbol]
                put-slab!:   [ProcedureType]
                get-slab:    [ProcedureType]
                evict-slab!: [ProcedureType]
                slab-stats:  [ProcedureType])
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
(def %remote-kv-port-override (make-parameter %no-port-override))

(def (make-remote-emmu-kv-slab-port-capability
       (id : :symbol)
       put-slab-fn
       get-slab-fn
       evict-slab-fn
       slab-stats-fn)
  (unless (%valid-port-id? id)
    (error "make-remote-emmu-kv-slab-port-capability: expected non-empty non-reserved symbol id" id))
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
    (materialize-capability-slice! cap)))

(def (remote-emmu-kv-slab-port-capability? x) => :boolean
  (if (capability-slice-instance? x RemoteEmmuKvSlabPortCap.) #t #f))

(def (remote-emmu-kv-slab-port-admissible? cap (ctx 'register)) => :boolean
  (if (and (remote-emmu-kv-slab-port-capability? cap)
           (engine-contract-admissible? cap ctx))
    #t #f))

(def (register-remote-emmu-kv-slab-port-capability! cap)
  (unless (remote-emmu-kv-slab-port-admissible? cap 'register)
    (error "register-remote-emmu-kv-slab-port-capability!: invalid RemoteEmmuKvSlabPortCap." cap))
  (materialize-capability-slice! cap)
  (atomic-box-set! %remote-kv-port-box cap (memory-order release))
  cap)

(def (compare-and-register-remote-emmu-kv-slab-port! expected-cap new-cap) => :boolean
  (unless (or (not expected-cap) (remote-emmu-kv-slab-port-capability? expected-cap))
    (error "compare-and-register-remote-emmu-kv-slab-port!: invalid expected-cap" expected-cap))
  (unless (remote-emmu-kv-slab-port-admissible? new-cap 'register)
    (error "compare-and-register-remote-emmu-kv-slab-port!: invalid new-cap" new-cap))
  (materialize-capability-slice! new-cap)
  (if (eq? (atomic-box-compare-and-swap!
             %remote-kv-port-box expected-cap new-cap (memory-order acquire-release))
           expected-cap)
    #t #f))

(def (clear-remote-emmu-kv-slab-port-capability!) => :void
  (atomic-box-set! %remote-kv-port-box #f (memory-order release))
  (void))

;; Wait-free O(1) zero-C4 active port lookup (`with-*` validates overrides once on scope entry).
(def (active-remote-emmu-kv-slab-port-capability)
  (let ((ov (%remote-kv-port-override)))
    (if (eq? ov %no-port-override)
      (atomic-box-ref %remote-kv-port-box (memory-order acquire))
      ov)))

(def (with-remote-emmu-kv-slab-port-capability cap thunk)
  (unless (procedure? thunk)
    (error "with-remote-emmu-kv-slab-port-capability: expected procedure thunk" thunk))
  (unless (or (not cap) (remote-emmu-kv-slab-port-admissible? cap 'scoped-override))
    (error "with-remote-emmu-kv-slab-port-capability: invalid cap" cap))
  (when cap (materialize-capability-slice! cap))
  (parameterize ((%remote-kv-port-override cap))
    (thunk)))

(for-each materialize-capability-slice!
          (list EpistemicSedimentPortContract
                EpistemicSedimentPortCap.
                RemoteEmmuKvSlabPortContract
                RemoteEmmuKvSlabPortCap.))
