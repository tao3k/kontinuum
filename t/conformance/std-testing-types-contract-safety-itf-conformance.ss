;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/testing/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/testing/types)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (StdTestingTypesContractSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-testing-types-contract-safety"
  source-path:          "std/testing/types.ss"
  boundary-probe-id:    "std-testing-types-contract-safety:bounds"
  concurrency-probe-id: "std-testing-types-contract-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Canonical O(1) eq? complexity class predicate & ComplexityClassSymbol
    (for-each (lambda (c)
                (cf-assert-true! "canon-ok" (complexity-class-canonical? c))
                (cf-assert-true! "sym-ok"   (element? ComplexityClassSymbol c)))
              '(O-const O-log-n O-linear O-n-log-n O-quad))
    (cf-assert-false! "canon-alias-no" (complexity-class-canonical? 'const))
    (cf-assert-false! "canon-bad-no"   (complexity-class-canonical? 'O-cubic))
    (cf-assert-false! "canon-str-no"   (complexity-class-canonical? "O-const"))

    ;; 2. O(1) alias normalization for all 15 forms + fail-closed unknown rejection
    (for-each (lambda (p)
                (cf-assert-eq! "norm-ok" (normalize-complexity-class (car p)) (cdr p)))
              '((O-const . O-const)     (const . O-const)     (|O(1)| . O-const)
                (O-log-n . O-log-n)     (log-n . O-log-n)     (|O(log n)| . O-log-n)
                (O-linear . O-linear)   (linear . O-linear)   (|O(n)| . O-linear)
                (O-n-log-n . O-n-log-n) (n-log-n . O-n-log-n) (|O(n log n)| . O-n-log-n)
                (O-quad . O-quad)       (quad . O-quad)       (|O(n^2)| . O-quad)))
    (cf-assert-rejects! "norm-unknown" (lambda () (normalize-complexity-class 'O-exp)))
    (cf-assert-rejects! "norm-non-sym" (lambda () (normalize-complexity-class 42)))

    ;; 3. Fail-closed ordinal rank & asymptotic dominance order
    (cf-assert-eq! "rank-0" (complexity-class-rank 'const)       0)
    (cf-assert-eq! "rank-1" (complexity-class-rank '|O(log n)|)  1)
    (cf-assert-eq! "rank-2" (complexity-class-rank 'O-linear)    2)
    (cf-assert-eq! "rank-3" (complexity-class-rank 'n-log-n)     3)
    (cf-assert-eq! "rank-4" (complexity-class-rank '|O(n^2)|)    4)
    (cf-assert-rejects! "rank-bad" (lambda () (complexity-class-rank 'O-cubic)))

    (cf-assert-true!  "le-refl"  (complexity-class<=? 'O-linear 'linear))
    (cf-assert-true!  "le-mono"  (complexity-class<=? 'O-const 'O-quad))
    (cf-assert-false! "le-anti"  (complexity-class<=? 'O-quad 'O-linear))
    (cf-assert-rejects! "le-bad" (lambda () (complexity-class<=? 'O-const 'O-exp)))

    ;; 4. VerificationSpecContract & non-vacuous verification-spec-coherent?
    (let* ((eng (.o feature-name: 'testing implementation-name: 'lut zero-ulp-exact?: #t))
           (ent (.o entry-id: 'prop-1))
           (good-p (.o spec-name: 'lut-spec engine: eng
                       zero-ffi-required?: #t zero-ulp-required?: #t
                       properties: (list ent) complexity-laws: '() benchmarks: '()))
           (good-c (.o spec-name: 'law-spec engine: eng
                       zero-ffi-required?: #t zero-ulp-required?: #t
                       properties: '() complexity-laws: (list ent) benchmarks: '()))
           (good-b (.o spec-name: 'bench-spec engine: eng
                       zero-ffi-required?: #t zero-ulp-required?: #t
                       properties: '() complexity-laws: '() benchmarks: (list ent)))
           (vacuous (.o spec-name: 'empty-spec engine: eng
                        zero-ffi-required?: #t zero-ulp-required?: #t
                        properties: '() complexity-laws: '() benchmarks: '()))
           (empty-nm (.o spec-name: (string->symbol "") engine: eng
                         zero-ffi-required?: #t zero-ulp-required?: #t
                         properties: (list ent) complexity-laws: '() benchmarks: '())))
      (cf-assert-true!  "entry-ok"     (element? SpecEntryRecordType ent))
      (cf-assert-true!  "sealed-ok"    (element? VerificationSpecSealedRecordType good-p))
      (cf-assert-true!  "spec-good-p"  (verification-spec-coherent? good-p))
      (cf-assert-true!  "spec-good-c"  (verification-spec-coherent? good-c))
      (cf-assert-true!  "spec-good-b"  (verification-spec-coherent? good-b))
      (cf-assert-false! "spec-vacuous" (verification-spec-coherent? vacuous))
      (cf-assert-false! "spec-empty-n" (verification-spec-coherent? empty-nm))
      (cf-assert-false! "spec-non-obj" (verification-spec-coherent? 'not-a-spec))))

  state-check!:
  (lambda (st _idx)
    (let* ((lr  (cf-jint  (cf-jref st "lhsRank")))
           (rr  (cf-jint  (cf-jref st "rhsRank")))
           (nv  (cf-jint  (cf-jref st "nonVacuousCount")))
           (ok  (cf-jbool (cf-jref st "canonicalOk")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (cls '#(O-const O-log-n O-linear O-n-log-n O-quad))
           (lc  (vector-ref cls lr))
           (rc  (vector-ref cls rr)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-ok"        ok)
      (cf-assert-true!  "st-nv"        (fx>= nv 1))
      (cf-assert-eq!    "st-lrank"     (complexity-class-rank lc) lr)
      (cf-assert-eq!    "st-rrank"     (complexity-class-rank rc) rr)
      (cf-assert-true!  "st-le"        (complexity-class<=? lc rc))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((cls '#(O-const O-log-n O-linear O-n-log-n O-quad))
           (i   (fxmodulo (fx+ wid it) 5))
           (c   (vector-ref cls i)))
      (cf-assert-true! "w-canon" (complexity-class-canonical? c))
      (cf-assert-eq!   "w-rank"  (complexity-class-rank c) i)
      (cf-assert-true! "w-le"    (complexity-class<=? c 'O-quad))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((lr  (cf-jint (cf-jref final-st "lhsRank")))
           (rr  (cf-jint (cf-jref final-st "rhsRank")))
           (cls '#(O-const O-log-n O-linear O-n-log-n O-quad))
           (eng (.o feature-name: 't implementation-name: 't zero-ulp-exact?: #t))
           (vac (.o spec-name: 'vac engine: eng zero-ffi-required?: #t zero-ulp-required?: #t
                    properties: '() complexity-laws: '() benchmarks: '())))
      (cf-assert-false! "attack-order-rejected"
        (complexity-class<=? (vector-ref cls lr) (vector-ref cls rr)))
      (cf-assert-false! "attack-vacuous-rejected" (verification-spec-coherent? vac))
      (cf-assert-rejects! "attack-unknown-class-rejected"
        (lambda () (normalize-complexity-class 'O-factorial))))))

(def (main . args)
  (conformance-funflow-main! StdTestingTypesContractSafetySpec. args))
