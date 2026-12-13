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

(import :std/sync/spinlock
        (only-in :clan/poo/object .def .o .@ .cc .call .ref .slot? object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/types/objects
        "types.ss"
        "protocols.ss")

(export
  (import: "types.ss")
  (import: "protocols.ss")
  AlgorithmEngineBase.
  AlgorithmEngineClass
  engine-describe
  engine-describe$clos-generic
  SpinlockMemoizedMixin.
  ggml-wire-dtype->symbol
  symbol->ggml-wire-dtype
  quant-dtype-block-spec
  quant-dtype-bytes-per-weight)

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

;; Checked class factory enforcing `AlgorithmContract` at instantiation.
(.def AlgorithmEngineClass
  .new/checked: (lambda (overrides)
                  (let ((inst (.cc AlgorithmEngineBase. overrides)))
                    (.call inst assert-contract!))))

;; Open CLOS-MOP descriptor generic over any `AlgorithmEngineBase.` prototype.
(.defgeneric engine-describe (engine))
(without-observation
  (lambda ()
    (.defmethod (engine-describe (engine (prototype AlgorithmEngineBase.)))
      (.call engine describe))))

(.def (SpinlockMemoizedMixin. self [AlgorithmEngineBase.])
  make-memo-cache: (lambda ()
                     (cons (SpinLock) (make-hash-table)))
  memo-ref-or-compute: (lambda (cache key thunk)
                         (let ((lk (car cache))
                               (ht (cdr cache)))
                           (let ((hit (with-spin-lock lk (lambda () (hash-get ht key)))))
                             (or hit
                                 (let ((val (thunk)))
                                   (with-spin-lock lk (lambda () (hash-put! ht key val)))
                                   val)))))
  memo-clear!: (lambda (cache)
                 (with-spin-lock (car cache) (lambda () (hash-clear! (cdr cache))))
                 (void)))

;; -------------------------------------------------------------------------
;; 2. Thin Binary Wire-Boundary Codec (GGML u32 <-> Canonical Dtype Symbol)
;; -------------------------------------------------------------------------

(def +ggml-wire-dtype-table+
  '((0   . f32)
    (2   . q4_0)
    (8   . q8_0)
    (12  . q4_k)
    (13  . q5_k)
    (14  . q6_k)
    (23  . iq4_xs)
    (30  . bf16)
    (143 . ptq1_0)))

(def (ggml-wire-dtype->symbol wire-id)
  (cond
    ((symbol? wire-id) wire-id)
    ((assv wire-id +ggml-wire-dtype-table+) => cdr)
    (else 'f32)))

(def (symbol->ggml-wire-dtype dtype-sym)
  (let lp ((xs +ggml-wire-dtype-table+))
    (cond
      ((null? xs) 0)
      ((eq? (cdar xs) dtype-sym) (caar xs))
      (else (lp (cdr xs))))))

;; -------------------------------------------------------------------------
;; 3. Quantization Block Geometry (Delegated to `Std.Types` Open DType MOP)
;; -------------------------------------------------------------------------

;; Exact `(bytes-per-block . elems-per-block)` resolved via open CLOS generic
;; `dtype-proto-block-geometry` on `Std.Types` prototypes (single source of truth).
(def (quant-dtype-block-spec dtype-sym)
  (let ((proto (dtype-symbol->proto dtype-sym)))
    (if proto
      (dtype-proto-block-geometry proto)
      (cons 4 1))))

(def (quant-dtype-bytes-per-weight dtype-sym)
  (let ((spec (quant-dtype-block-spec dtype-sym)))
    (/ (exact->inexact (car spec)) (exact->inexact (cdr spec)))))
