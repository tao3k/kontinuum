;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Yuanxu Standard Library POO Prototypes & Quant Physics
;;; (`std/contracts/objects.ss`).
;;;
;;; Provides inheritable POO base prototypes (`AlgorithmEngineBase.`,
;;; `SpinlockMemoizedMixin.`), the single binary GGML wire-dtype codec,
;;; and first-principles quantization block physics so downstream planes
;;; inherit cleanly via POO without duplicating boilerplate.

(import :std/sync/spinlock
        (only-in :clan/poo/object .def .o .@ .call .ref .slot? object?)
        (only-in :clan/poo/type element?)
        "types.ss")

(export
  (import: "types.ss")
  AlgorithmEngineBase.
  SpinlockMemoizedMixin.
  ggml-wire-dtype->symbol
  symbol->ggml-wire-dtype
  quant-dtype-block-spec
  quant-dtype-bytes-per-weight)

;; -------------------------------------------------------------------------
;; 1. Inheritable POO Algorithm & Spinlock-Memoization Prototypes
;; -------------------------------------------------------------------------

(.def (AlgorithmEngineBase. self [])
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
;; 3. First-Principles Algebraic Quantization Block Geometry
;; -------------------------------------------------------------------------

;; Exact `(bytes-per-block . elems-per-block)` mathematical layout per quant format.
(def (quant-dtype-block-spec dtype-sym)
  (case dtype-sym
    ((q4_0)   (cons 18 32))
    ((q8_0)   (cons 34 32))
    ((q4_k)   (cons 144 256))
    ((q5_k)   (cons 176 256))
    ((q6_k)   (cons 210 256))
    ((iq4_xs) (cons 136 256))
    ((bf16)   (cons 2 1))
    ((ptq1_0) (cons 28 128))
    ((f32)    (cons 4 1))
    (else     (cons 4 1))))

(def (quant-dtype-bytes-per-weight dtype-sym)
  (let ((spec (quant-dtype-block-spec dtype-sym)))
    (/ (exact->inexact (car spec)) (exact->inexact (cdr spec)))))
