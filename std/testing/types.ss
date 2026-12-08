;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Yuanxu Standard Library Testing Types (`std/testing/types.ss`).
;;;
;;; Canonical POO contracts and asymptotic complexity class symbols for
;;; declarative property-based testing, empirical time-complexity verification,
;;; and zero-allocation microbenchmarking across `Std.Algorithms`.

(import (only-in :clan/poo/object .cc .o object?)
        (only-in :clan/poo/type define-type Type. Any Bool Object Symbol Or Exactly)
        :clan/poo/types/object-contract)

(export
  ComplexityClassSymbol
  VerificationSpecContract
  StdTestingScopeType
  normalize-complexity-class)

;; Canonical asymptotic upper-bound classes (zero-digit identifiers).
(define-type ComplexityClassSymbol
  (Or (Exactly 'O-const)
      (Exactly 'O-log-n)
      (Exactly 'O-linear)
      (Exactly 'O-n-log-n)
      (Exactly 'O-quad)))

;; Accepts either canonical symbols (`'O-const`, `'O-linear`, ...), short
;; aliases (`'const`, `'log-n`, `'linear`, `'n-log-n`, `'quad`), or vertical-bar
;; Big-O symbols (`'|O(1)|`, `'|O(log n)|`, `'|O(n)|`, `'|O(n log n)|`, `'|O(n^2)|`).
(def (normalize-complexity-class cls)
  (case cls
    ((O-const   const   |O(1)|)       'O-const)
    ((O-log-n   log-n   |O(log n)|)   'O-log-n)
    ((O-linear  linear  |O(n)|)       'O-linear)
    ((O-n-log-n n-log-n |O(n log n)|) 'O-n-log-n)
    ((O-quad    quad    |O(n^2)|)     'O-quad)
    (else
     (error "Unknown complexity class; expected O-const, O-log-n, O-linear, O-n-log-n, or O-quad"
            cls))))

;; Formal POO contract that every declarative algorithm verification spec
;; prototype must satisfy.
(def VerificationSpecContract
  (.cc ObjectContract.
       identity: 'kontinuum.std.verification-spec-contract
       extra-fields: 'delegate
       constraints: (list Object)
       responsibilities:
       (.o spec-name: Symbol
           engine: Object
           zero-ffi-required?: Bool
           zero-ulp-required?: Bool
           properties: Any
           complexity-laws: Any
           benchmarks: Any)))

(define-type (StdTestingScopeType @ Type.)
  identity: 'std/testing-scope
  .element?: (lambda (x) (object? x)))
