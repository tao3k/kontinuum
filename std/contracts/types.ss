;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Yuanxu Standard Library Contracts (`std/contracts/types.ss`).
;;;
;;; Single source of truth for canonical domain symbols, reusable POO
;;; algorithm/feature contracts, and Yuanxu feature scope contract builders.

(import (only-in :clan/poo/object .cc .o .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Object Symbol String Bool Or Exactly element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract)

(export
  PositiveInt
  NonNegativeInt
  PositiveReal
  UnitIntervalReal
  QuantDtypeSymbol
  AccumulatorPrecisionSymbol
  AlgorithmContract
  make-feature-scope-contract
  StdContractsScopeType)

(define-type (PositiveInt @ Type.)
  identity: 'std/positive-int
  .element?: (lambda (x) (and (exact-integer? x) (> x 0))))

(define-type (NonNegativeInt @ Type.)
  identity: 'std/non-negative-int
  .element?: (lambda (x) (and (exact-integer? x) (>= x 0))))

(define-type (PositiveReal @ Type.)
  identity: 'std/positive-real
  .element?: (lambda (x) (and (real? x) (> x 0.0))))

(define-type (UnitIntervalReal @ Type.)
  identity: 'std/unit-interval-real
  .element?: (lambda (x) (and (real? x) (>= x 0.0) (<= x 1.0))))

(define-type QuantDtypeSymbol
  (Or (Exactly 'q4_0)
      (Exactly 'q8_0)
      (Exactly 'q4_k)
      (Exactly 'q5_k)
      (Exactly 'q6_k)
      (Exactly 'iq4_xs)
      (Exactly 'bf16)
      (Exactly 'ptq1_0)
      (Exactly 'f32)))

(define-type AccumulatorPrecisionSymbol
  (Or (Exactly 'fp32-zero-ulp)
      (Exactly 'fp16-high-throughput)))

;; Formal POO contract that every registered algorithm prototype / engine
;; must satisfy: formal canonical Feature Name + Implementation Name +
;; explicit zero-ULP exactness declaration.
(def AlgorithmContract
  (.cc ObjectContract.
       identity: 'kontinuum.std.algorithm-contract
       extra-fields: 'delegate
       constraints: (list Object)
       responsibilities:
       (.o feature-name: Symbol
           implementation-name: Symbol
           zero-ulp-exact?: Bool)))

;; Factory eliminating repetitive Yuanxu feature scope-contract boilerplate.
(def (make-feature-scope-contract scope-id slot-name expected-feature expected-impl
                                  required-export-slot: (required-export-slot #f))
  (let ((pred (lambda (scope)
                (and (object? scope)
                     (.slot? scope slot-name)
                     (let ((feat (.ref scope slot-name)))
                       (and (object? feat)
                            (eq? (.ref feat 'feature) expected-feature)
                            (eq? (.ref feat 'implementation) expected-impl)
                            (or (not required-export-slot)
                                (and (.slot? feat required-export-slot)
                                     (object? (.ref feat required-export-slot))))))))))
    (define-type (ScopeType @ Type.)
      identity: scope-id
      .element?: pred)
    ScopeType))

(define-type (StdContractsScopeType @ Type.)
  identity: 'std/contracts-scope
  .element?: (lambda (x) (object? x)))
