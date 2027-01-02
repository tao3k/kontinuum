;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/testing/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/test
        (only-in :std/test/base test-suite! test-result-ok?)
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .call object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects)

(include "conformance-funflow-runner.ss")

(.def (%TestExactEngine. @ [AlgorithmEngineBase.])
  feature-name: 'test-exact-feature
  zero-ffi?: #t
  zero-ulp-exact?: #t)

(.def (%TestBadFfiEngine. @ [AlgorithmEngineBase.])
  feature-name: 'test-bad-ffi
  zero-ffi?: #f
  zero-ulp-exact?: #f)

(.def (%ValidChildSpec. @ [AlgorithmVerificationSpec.])
  spec-name: 'valid-child-spec
  engine: %TestExactEngine.
  expected-feature: 'test-exact-feature
  zero-ffi-required?: #t
  zero-ulp-required?: #t
  properties:
    (list (make-PropertyEntry "nonneg-square" 5 42 '(n) (list (lambda (_rng) 3)) (lambda (_spec n) (>= (* n n) 0))))
  complexity-laws: '()
  benchmarks: '())

(.def (%BadFeatureSpec. @ [AlgorithmVerificationSpec.])
  spec-name: 'bad-feature-spec
  engine: %TestExactEngine.
  expected-feature: 'wrong-feature)

(.def (%BadFfiSpec. @ [AlgorithmVerificationSpec.])
  spec-name: 'bad-ffi-spec
  engine: %TestBadFfiEngine.
  zero-ffi-required?: #t)

(.def (%BadUlpSpec. @ [AlgorithmVerificationSpec.])
  spec-name: 'bad-ulp-spec
  engine: %TestBadFfiEngine.
  zero-ffi-required?: #f
  zero-ulp-required?: #t)

(.def (StdTestingObjectsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-testing-objects-safety"
  source-path:          "std/testing/objects.ss"
  boundary-probe-id:    "std-testing-objects-safety:bounds"
  concurrency-probe-id: "std-testing-objects-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & contract facade
    (cf-assert-true! "sealed" (algorithm-verification-objects-sealed?))
    (cf-assert-true! "base"   (object? AlgorithmVerificationSpec.))
    (cf-assert-true! "facade" (object? AlgorithmVerificationObjectsContract.))

    ;; 2. Fail-closed format-fixed-dec (finite, zero-pad, negative, non-finite, non-real)
    (cf-assert-true! "fmt-pos"   (string=? (format-fixed-dec 1.05) "1.05"))
    (cf-assert-true! "fmt-neg"   (string=? (format-fixed-dec -0.03) "-0.03"))
    (cf-assert-true! "fmt-zero"  (string=? (format-fixed-dec 0) "0.00"))
    (cf-assert-true! "fmt-nan"   (string=? (format-fixed-dec +nan.0) "NaN"))
    (cf-assert-true! "fmt-pinf"  (string=? (format-fixed-dec +inf.0) "+Inf"))
    (cf-assert-true! "fmt-ninf"  (string=? (format-fixed-dec -inf.0) "-Inf"))
    (cf-assert-true! "fmt-nonr"  (string=? (format-fixed-dec "bad") "NaN"))

    ;; 3. Pure fail-closed spec admissibility & verify-contract! / run-all!
    (cf-assert-true!  "adm-base"  (algorithm-verification-spec-admissible? AlgorithmVerificationSpec.))
    (cf-assert-true!  "adm-valid" (algorithm-verification-spec-admissible? %ValidChildSpec.))
    (cf-assert-false! "adm-nobj"  (algorithm-verification-spec-admissible? 'not-obj))
    (cf-assert-false! "adm-feat"  (algorithm-verification-spec-admissible? %BadFeatureSpec.))
    (cf-assert-false! "adm-ffi"   (algorithm-verification-spec-admissible? %BadFfiSpec.))
    (cf-assert-false! "adm-ulp"   (algorithm-verification-spec-admissible? %BadUlpSpec.))
    (cf-assert-true!  "vc-ok"     (.call %ValidChildSpec. verify-contract!))
    (for-each
      (lambda (bad)
        (let ((threw? (with-catch (lambda (_e) #t) (lambda () (.call bad verify-contract!) #f))))
          (cf-assert-true! "vc-bad-throws" threw?)))
      (list %BadFeatureSpec. %BadFfiSpec. %BadUlpSpec.))

    ;; 4. run-all! & summarize-verification-report (all-pass, failed report, non-list fail-closed)
    (let* ((rep (.call %ValidChildSpec. run-all!))
           (sum (summarize-verification-report rep)))
      (cf-assert-true! "sum-cok"  (cdr (assq 'contract-ok? sum)))
      (cf-assert-eq!   "sum-pass" (cdr (assq 'passed-count sum)) 1)
      (cf-assert-eq!   "sum-fail" (cdr (assq 'failed-count sum)) 0)
      (cf-assert-true! "sum-all"  (cdr (assq 'all-passed? sum))))
    (let ((bad-sum (summarize-verification-report 'not-a-list))
          (mix-sum (summarize-verification-report
                     (list (cons 'contract-ok? #t)
                           (cons 'properties (list (make-PropertyReport "p1" #f 1 42 1 '((n . 0)) "boom")))
                           (cons 'complexity (list (make-ComplexityReport "c1" 'O-const #t '(10) '(1.0) 0.0 0.5 0.0 0.0 '(0.0) "ok")))
                           (cons 'benchmarks (list (make-BenchmarkReport "b1" #f 10 1.0 100.0 0.0 0 0.5 #f "slow")))))))
      (cf-assert-false! "bsum-all" (cdr (assq 'all-passed? bad-sum)))
      (cf-assert-eq!    "bsum-f"   (cdr (assq 'failed-count bad-sum)) 1)
      (cf-assert-eq!    "msum-p"   (cdr (assq 'passed-count mix-sum)) 1)
      (cf-assert-eq!    "msum-f"   (cdr (assq 'failed-count mix-sum)) 2)
      (cf-assert-false! "msum-all" (cdr (assq 'all-passed? mix-sum))))

    ;; 5. verify-spec-in-test-suite! integration with :std/test
    (let ((suite (test-suite "w69-std-testing-objects"
                   (verify-spec-in-test-suite! %ValidChildSpec.))))
      (cf-assert-true! "std-test-ok" (test-result-ok? (test-suite! suite)))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true!  "p8-sealed" (algorithm-verification-objects-sealed?))
    (cf-assert-true!  "p8-adm"    (algorithm-verification-spec-admissible? %ValidChildSpec.))
    (cf-assert-false! "p8-bad"    (algorithm-verification-spec-admissible? %BadFfiSpec.))
    (cf-assert-true!  "p8-fmt"    (string=? (format-fixed-dec (fl+ 1.05 (exact->inexact wid)))
                                            (string-append (number->string (fx+ 1 wid)) ".05")))
    (cf-assert-true!  "p8-nan"    (string=? (format-fixed-dec +nan.0) "NaN")))

  check-state!:
  (lambda (st tag)
    (let ((chk   (cf-state-int  st "checkedSpecs"))
          (pass  (cf-state-int  st "passedChecks"))
          (inv?  (cf-state-bool st "invalidSpecAdmitted"))
          (nfc?  (cf-state-bool st "nonFiniteCrashObserved"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-true!  (string-append tag ":chk")  (fx>= chk 0))
      (cf-assert-true!  (string-append tag ":pass") (fx>= pass 0))
      (cf-assert-false! (string-append tag ":no-inv") inv?)
      (cf-assert-false! (string-append tag ":no-nfc") nfc?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (algorithm-verification-objects-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdTestingObjectsSafetySpec. args))
