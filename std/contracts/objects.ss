;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Yuanxu Standard Library POO Prototypes & Quant Physics
;;; (`std/contracts/objects.ss`).
;;;
;;; Provides inheritable POO base prototypes (`AlgorithmEngineBase.`,
;;; `SpinlockMemoizedMixin.`), CLOS-MOP protocol composition (`protocols.ss`),
;;; the single binary GGML wire-dtype codec, and quantization block geometry
;;; delegated directly to `Std.Types`'s open `DTypeProto.` hierarchy (SSOT).

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .def .o .@ .cc .call .ref .mix .slot? object? force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/types/objects
        "types.ss"
        "protocols.ss"
        "rate-distortion.ss"
        "shannon-channel.ss"
        "roofline.ss"
        "tail-stability.ss"
        "resource-envelope.ss"
        "right-affine-state-manifold.ss"
        "thermodynamic-hierarchy.ss"
        "epistemic-federation-envelope.ss"
        "vocab-quotient-manifold.ss"
        "joint-embedding-world.ss")

(export
  (import: "types.ss")
  (import: "protocols.ss")
  (import: "rate-distortion.ss")
  (import: "shannon-channel.ss")
  (import: "roofline.ss")
  (import: "tail-stability.ss")
  (import: "resource-envelope.ss")
  (import: "right-affine-state-manifold.ss")
  (import: "thermodynamic-hierarchy.ss")
  (import: "epistemic-federation-envelope.ss")
  (import: "vocab-quotient-manifold.ss")
  (import: "joint-embedding-world.ss")
  AlgorithmEngineBase.
  AlgorithmEngineClass
  engine-describe
  engine-describe$clos-generic
  SpinlockMemoizedMixin.
  +ggml-wire-dtype-table+
  ggml-wire-dtype-id-valid?
  ggml-wire-dtype-symbol-valid?
  ggml-wire-dtype-table-bijective?
  ggml-wire-dtype->symbol
  symbol->ggml-wire-dtype
  ggml-wire-dtype->symbol/strict
  symbol->ggml-wire-dtype/strict
  quant-dtype-block-spec-valid?
  quant-dtype-block-spec
  quant-dtype-block-spec/strict
  quant-dtype-bytes-per-weight
  quant-dtype-bytes-per-weight/strict)

;; -------------------------------------------------------------------------
;; 1. Inheritable POO Algorithm & Spinlock-Memoization Prototypes
;; -------------------------------------------------------------------------

;; Inherits `ContractProtocolMixin.` so EVERY existing `Std.Algorithms` engine
;; automatically gains CLOS-MOP `contract-and` / `policy-append` /
;; `epistemic-lifecycle` / `engine-specialize` participation with zero edits!
(.def (AlgorithmEngineBase. self [ContractProtocolMixin.])
  feature-name: 'unspecified-feature
  implementation-name: 'unspecified-implementation
  zero-ulp-exact?: #t
  describe: (lambda ()
              (list (cons 'feature (.@ self feature-name))
                    (cons 'implementation (.@ self implementation-name))
                    (cons 'zero-ulp-exact? (.@ self zero-ulp-exact?))))
  assert-contract!: (lambda ()
                      (unless (element? AlgorithmContract self)
                        (error "AlgorithmContract violation" self))
                      self))

;; Checked class factory enforcing `AlgorithmContract` at instantiation
;; while preserving `AlgorithmEngineBase.` in `%supers` for CLOS MOP dispatch.
(.def AlgorithmEngineClass
  .new/checked: (lambda (overrides)
                  (let ((inst (cond
                                ((object? overrides)
                                 (.mix overrides AlgorithmEngineBase.))
                                ((list? overrides)
                                 (.mix (apply .cc (.o) overrides) AlgorithmEngineBase.))
                                (else
                                 (error "AlgorithmEngineClass.new/checked: expected POO object or override list"
                                        overrides)))))
                    (.call inst assert-contract!))))

;; Open CLOS-MOP descriptor generic over any `AlgorithmEngineBase.` prototype.
(.defgeneric engine-describe (engine))
(without-observation
  (lambda ()
    (.defmethod (engine-describe (engine (prototype AlgorithmEngineBase.)))
      (.call engine describe))))

;; Private sentinel distinguishing a genuine cache miss from a cached `#f` value.
(def +memo-cache-miss+ (gensym 'memo-cache-miss))

(.def (SpinlockMemoizedMixin. self [AlgorithmEngineBase.])
  make-memo-cache: (lambda ()
                     (make-atomic-box (make-concurrent-table)))
  memo-ref-or-compute: (lambda (cache key thunk)
                         (unless (atomic-box? cache)
                           (error "SpinlockMemoizedMixin.memo-ref-or-compute: expected atomic-box cache" cache))
                         (unless (procedure? thunk)
                           (error "SpinlockMemoizedMixin.memo-ref-or-compute: expected thunk procedure" thunk))
                         (let* ((tbl (atomic-box-ref cache (memory-order acquire)))
                                (hit (concurrent-table-ref tbl key +memo-cache-miss+)))
                           (if (eq? hit +memo-cache-miss+)
                             (let ((val (thunk)))
                               (concurrent-table-set! tbl key val)
                               val)
                             hit)))
  memo-clear!: (lambda (cache)
                 (unless (atomic-box? cache)
                   (error "SpinlockMemoizedMixin.memo-clear!: expected atomic-box cache" cache))
                 (atomic-box-set! cache (make-concurrent-table) (memory-order release))
                 (void)))

;; -------------------------------------------------------------------------
;; 2. Thin Binary Wire-Boundary Codec (GGML u32 <-> Canonical Dtype Symbol)
;; -------------------------------------------------------------------------

(def +ggml-wire-dtype-table+
  '((0   . f32)
    (2   . q4_0)
    (6   . q5_0)
    (8   . q8_0)
    (12  . q4_k)
    (13  . q5_k)
    (14  . q6_k)
    (23  . iq4_xs)
    (30  . bf16)
    (143 . ptq1_0)))

(def +ggml-wire-id-max+ 143)

(def +ggml-wire-id->sym-vec+
  (let ((v (make-vector (fx+ +ggml-wire-id-max+ 1) #f)))
    (for-each (lambda (p) (vector-set! v (car p) (cdr p)))
              +ggml-wire-dtype-table+)
    v))

(def +ggml-sym->wire-id-ht+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht (cdr p) (car p)))
              +ggml-wire-dtype-table+)
    ht))

(def (ggml-wire-dtype-id-valid? wire-id) => :boolean
  (if (and (fixnum? wire-id)
           (fx>= wire-id 0)
           (fx<= wire-id +ggml-wire-id-max+)
           (vector-ref +ggml-wire-id->sym-vec+ wire-id))
    #t
    #f))

(def (ggml-wire-dtype-symbol-valid? dtype-sym) => :boolean
  (if (and (symbol? dtype-sym) (hash-key? +ggml-sym->wire-id-ht+ dtype-sym))
    #t
    #f))

(def (ggml-wire-dtype-table-bijective? table) => :boolean
  (if (and (pair? table) (list? table)
           (let lp ((xs table) (seen-ids '()) (seen-syms '()))
             (cond
               ((null? xs) #t)
               ((not (and (pair? (car xs))
                          (fixnum? (caar xs)) (fx>= (caar xs) 0)
                          (symbol? (cdar xs))))
                #f)
               ((or (memv (caar xs) seen-ids)
                    (memq (cdar xs) seen-syms))
                #f)
               (else (lp (cdr xs) (cons (caar xs) seen-ids) (cons (cdar xs) seen-syms))))))
    #t
    #f))

(def (ggml-wire-dtype->symbol wire-id)
  (cond
    ((symbol? wire-id) wire-id)
    ((and (fixnum? wire-id) (fx>= wire-id 0) (fx<= wire-id +ggml-wire-id-max+))
     (or (vector-ref +ggml-wire-id->sym-vec+ wire-id) 'f32))
    (else 'f32)))

(def (symbol->ggml-wire-dtype dtype-sym)
  (if (symbol? dtype-sym)
    (or (hash-get +ggml-sym->wire-id-ht+ dtype-sym) 0)
    0))

(def (ggml-wire-dtype->symbol/strict wire-id)
  (cond
    ((and (symbol? wire-id) (hash-key? +ggml-sym->wire-id-ht+ wire-id)) wire-id)
    ((and (fixnum? wire-id) (fx>= wire-id 0) (fx<= wire-id +ggml-wire-id-max+))
     (or (vector-ref +ggml-wire-id->sym-vec+ wire-id)
         (error "ggml-wire-dtype->symbol/strict: unknown GGML wire dtype" wire-id)))
    (else (error "ggml-wire-dtype->symbol/strict: unknown GGML wire dtype" wire-id))))

(def (symbol->ggml-wire-dtype/strict dtype-sym)
  (unless (symbol? dtype-sym)
    (error "symbol->ggml-wire-dtype/strict: expected dtype symbol" dtype-sym))
  (or (hash-get +ggml-sym->wire-id-ht+ dtype-sym)
      (error "symbol->ggml-wire-dtype/strict: unknown GGML dtype symbol" dtype-sym)))

;; -------------------------------------------------------------------------
;; 3. Quantization Block Geometry (Delegated to `Std.Types` Open DType MOP
;;    with O(1) Pre-Indexed Fast Path for Canonical Wire DTypes)
;; -------------------------------------------------------------------------

(def (quant-dtype-block-spec-valid? spec) => :boolean
  (if (and (pair? spec)
           (fixnum? (car spec)) (fx> (car spec) 0)
           (fixnum? (cdr spec)) (fx> (cdr spec) 0))
    #t
    #f))

(def +quant-dtype-block-spec-ht+
  (let ((ht (make-hash-table-eq)))
    (for-each
      (lambda (p)
        (let* ((sym (cdr p))
               (proto (dtype-symbol->proto sym)))
          (when proto
            (let ((spec (dtype-proto-block-geometry proto)))
              (when (quant-dtype-block-spec-valid? spec)
                (hash-put! ht sym spec))))))
      +ggml-wire-dtype-table+)
    ht))

(def +quant-dtype-bpw-ht+
  (let ((ht (make-hash-table-eq)))
    (hash-for-each
      (lambda (sym spec)
        (hash-put! ht sym (/ (exact->inexact (car spec)) (exact->inexact (cdr spec)))))
      +quant-dtype-block-spec-ht+)
    ht))

;; Exact `(bytes-per-block . elems-per-block)` resolved via O(1) cache for
;; canonical dtypes and open CLOS generic `dtype-proto-block-geometry` fallback.
(def (quant-dtype-block-spec dtype-sym)
  (or (and (symbol? dtype-sym) (hash-get +quant-dtype-block-spec-ht+ dtype-sym))
      (let ((proto (and (symbol? dtype-sym) (dtype-symbol->proto dtype-sym))))
        (if proto
          (dtype-proto-block-geometry proto)
          (cons 4 1)))))

(def (quant-dtype-block-spec/strict dtype-sym)
  (or (and (symbol? dtype-sym) (hash-get +quant-dtype-block-spec-ht+ dtype-sym))
      (let ((proto (and (symbol? dtype-sym) (dtype-symbol->proto dtype-sym))))
        (unless proto
          (error "quant-dtype-block-spec/strict: unknown quant dtype" dtype-sym))
        (let ((spec (dtype-proto-block-geometry proto)))
          (unless (quant-dtype-block-spec-valid? spec)
            (error "quant-dtype-block-spec/strict: malformed block geometry" dtype-sym spec))
          spec))))

(def (quant-dtype-bytes-per-weight dtype-sym)
  (or (and (symbol? dtype-sym) (hash-get +quant-dtype-bpw-ht+ dtype-sym))
      (let ((spec (quant-dtype-block-spec dtype-sym)))
        (unless (quant-dtype-block-spec-valid? spec)
          (error "quant-dtype-bytes-per-weight: malformed block geometry" dtype-sym spec))
        (/ (exact->inexact (car spec)) (exact->inexact (cdr spec))))))

(def (quant-dtype-bytes-per-weight/strict dtype-sym)
  (or (and (symbol? dtype-sym) (hash-get +quant-dtype-bpw-ht+ dtype-sym))
      (let ((spec (quant-dtype-block-spec/strict dtype-sym)))
        (/ (exact->inexact (car spec)) (exact->inexact (cdr spec))))))

(unless (ggml-wire-dtype-table-bijective? +ggml-wire-dtype-table+)
  (error "std/contracts/objects: +ggml-wire-dtype-table+ bijection invariant violated"))

(for-each force-object
          (list AlgorithmEngineBase.
                AlgorithmEngineClass
                SpinlockMemoizedMixin.))
