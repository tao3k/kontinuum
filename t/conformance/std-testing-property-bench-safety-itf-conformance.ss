;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/testing/property-bench.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/testing/property-bench)

(include "conformance-funflow-runner.ss")

(.def (StdTestingPropertyBenchSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-testing-property-bench-safety"
  source-path:          "std/testing/property-bench.ss"
  boundary-probe-id:    "std-testing-property-bench-safety:bounds"
  concurrency-probe-id: "std-testing-property-bench-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO facade & deterministic 30-bit fixnum PRNG
    (cf-assert-true! "sealed" (property-bench-sealed?))
    (cf-assert-true! "facade" (object? PropertyBenchEngine.))
    (let ((r1 (make-seed-rng 42))
          (r2 (make-seed-rng 42)))
      (do ((i 0 (fx+ i 1))) ((fx>= i 16))
        (let ((a (rng-next-nat! r1))
              (b (rng-next-nat! r2)))
          (cf-assert-eq! "rng-det" a b)
          (cf-assert-true! "rng-30b" (and (fx>= a 0) (fx<= a #x3FFFFFFF)))))
      (cf-assert-eq! "rng-lo>=hi" (rng-int-range! r1 9 5) 9)
      (let ((iv (rng-int-range! r1 10 20))
            (fv (rng-real-range! r1 1.0 2.0))
            (saw-above-lo? #f))
        (cf-assert-true! "rng-iv" (and (fx>= iv 10) (fx<= iv 20)))
        (cf-assert-true! "rng-fv" (and (fl>= fv 1.0) (fl<= fv 2.0)))
        (do ((k 0 (fx+ k 1))) ((fx>= k 16))
          (let ((v (rng-int-range! r1 10 20)))
            (cf-assert-true! "rng-iv-b" (and (fx>= v 10) (fx<= v 20)))
            (when (fx> v 10) (set! saw-above-lo? #t))))
        (cf-assert-true! "rng-nontrivial" saw-above-lo?)))

    ;; 2. Generators + fail-closed empty gen-one-of
    (cf-assert-true! "one-of-empty-err" (cf-rejects-error? (lambda () (gen-one-of '()))))
    (let ((rng (make-seed-rng 7)))
      (cf-assert-true! "gen-fx"  (fixnum? ((gen-fixnum-range 1 5) rng)))
      (cf-assert-true! "gen-fl"  (flonum? ((gen-flonum-range 0.0 1.0) rng)))
      (cf-assert-true! "gen-bl"  (boolean? ((gen-bool) rng)))
      (cf-assert-true! "gen-one" (not (not (memq ((gen-one-of '(a b c)) rng) '(a b c)))))
      (cf-assert-true! "gen-lst" (list? ((gen-list-of 2 4 (gen-fixnum-range 0 9)) rng)))
      (cf-assert-true! "gen-s32" (s32vector? ((gen-s32vector 4 4 -5 5) rng)))
      (cf-assert-true! "gen-f32" (f32vector? ((gen-f32vector 4 4 0.0 1.0) rng)))
      (cf-assert-true! "gen-f64" (f64vector? ((gen-f64vector 4 4 0.0 1.0) rng)))
      (cf-assert-true! "gen-u8"  (u8vector? ((gen-u8vector 4 4) rng)))
      (let ((toks ((gen-token-sequence 12 12 32 4) rng)))
        (cf-assert-eq! "gen-tok-len" (s32vector-length toks) 12)))

    ;; 3. Single-table O(N) merge-named-entries preserves order and child overrides
    (let* ((e1 (make-property-entry 'p1 5 1 '(x) (list (gen-fixnum-range 1 5)) (lambda (_s x) (fx> x 0))))
           (e2 (make-property-entry 'p2 5 2 '(x) (list (gen-fixnum-range 1 5)) (lambda (_s x) (fx> x 0))))
           (e1-ov (make-property-entry 'p1 9 3 '(x) (list (gen-fixnum-range 1 5)) (lambda (_s x) (fx> x 0))))
           (merged (merge-named-entries (list (list e1 e2)) (list e1-ov))))
      (cf-assert-eq! "merge-len" (length merged) 2)
      (cf-assert-eq! "merge-o0"  (PropertyEntry-name (car merged)) 'p1)
      (cf-assert-eq! "merge-ov"  (PropertyEntry-trials (car merged)) 9)
      (cf-assert-eq! "merge-o1"  (PropertyEntry-name (cadr merged)) 'p2))

    ;; 4. Property runner: pass, falsify, and exception with atomic fault accounting
    (reset-property-bench-fault-count!)
    (cf-assert-eq! "fc-0" (property-bench-fault-count) 0)
    (let* ((ep (make-property-entry 'ok 8 11 '(x) (list (gen-fixnum-range 1 10)) (lambda (_s x) (fx>= x 1))))
           (ef (make-property-entry 'fl 8 11 '(x) (list (gen-fixnum-range 1 10)) (lambda (_s _x) #f)))
           (ee (make-property-entry 'ex 8 11 '(x) (list (gen-fixnum-range 1 10)) (lambda (_s _x) (error "boom"))))
           (rp (run-property-entry #f ep))
           (rf (run-property-entry #f ef))
           (re (run-property-entry #f ee)))
      (cf-assert-true!  "rp-ok"  (PropertyReport-passed? rp))
      (cf-assert-false! "rf-no"  (PropertyReport-passed? rf))
      (cf-assert-false! "re-no"  (PropertyReport-passed? re))
      (cf-assert-true!  "fc-inc" (fx>= (property-bench-fault-count) 1)))
    (reset-property-bench-fault-count!)
    (cf-assert-eq! "fc-rst" (property-bench-fault-count) 0)

    ;; 5. OLS log-log slope, complexity models, and microbenchmark runner
    (cf-assert-true! "slope-lin"  (let ((s (compute-log-log-slope '(10 100 1000) '(100.0 1000.0 10000.0))))
                                    (and (fl> s 0.95) (fl< s 1.05))))
    (cf-assert-true! "slope-c0"   (fl< (flabs (compute-log-log-slope '(10 100 1000) '(50.0 50.0 50.0))) 0.01))
    (cf-assert-true! "slope-empty" (fl= (compute-log-log-slope '() '()) 0.0))
    (cf-assert-true! "slope-mis"   (fl= (compute-log-log-slope '(10 20) '(10.0)) 0.0))
    (cf-assert-true! "max-slp-c"   (fl= (complexity-class-max-slope 'O-const) 0.35))
    (cf-assert-true! "mod-log2"    (fl< (flabs (fl- (complexity-class-model-value 'O-log-n 8) 3.0)) 1e-6))
    (let* ((ce-bad (make-complexity-entry 'bad 'O-const '(10) (lambda (_s n) n) (lambda (_s _fx _n) 0)))
           (ce-ok  (make-complexity-entry 'c0 'O-const '(10 100)
                     (lambda (_s n) n) (lambda (_s _fx _n) 1)
                     min-sample-ms: 0.1 samples: 3 max-slope: 2.0))
           (be-ok  (make-benchmark-entry 'b0 (lambda (_s) 0) (lambda (_s _fx) 1)
                     iters: 20 warmup: 4 samples: 3 max-us-per-op: 50000.0 max-bytes-per-op: 1000000.0))
           (be-hi  (make-benchmark-entry 'b1 (lambda (_s) 0) (lambda (_s _fx) 1)
                     iters: 20 warmup: 4 samples: 3 max-us-per-op: 0.0)))
      (cf-assert-true!  "ce-1sz-err" (cf-rejects-error? (lambda () (run-complexity-entry #f ce-bad))))
      (cf-assert-true!  "ce-ok-pass" (ComplexityReport-passed? (run-complexity-entry #f ce-ok)))
      (cf-assert-true!  "be-ok-pass" (BenchmarkReport-passed? (run-benchmark-entry #f be-ok)))
      (cf-assert-false! "be-hi-fail" (BenchmarkReport-passed? (run-benchmark-entry #f be-hi)))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (property-bench-sealed?))
    (let* ((rng (make-seed-rng (fx+ 100 (fx+ wid iter))))
           (v   (rng-int-range! rng 1 100)))
      (cf-assert-true! "p8-rng" (and (fx>= v 1) (fx<= v 100))))
    (let ((s (compute-log-log-slope '(10 100) '(100.0 1000.0))))
      (cf-assert-true! "p8-slope" (and (fl> s 0.95) (fl< s 1.05)))))

  check-state!:
  (lambda (st tag)
    (let ((msk   (cf-state-int  st "rngMask"))
          (tr    (cf-state-int  st "trialsExecuted"))
          (fl    (cf-state-int  st "faultsRecorded"))
          (bad?  (cf-state-bool st "silentExceptionOrMergeDriftObserved"))
          (seal? (cf-state-bool st "benchSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":mask") msk #x3FFFFFFF)
      (cf-assert-true!  (string-append tag ":fl-bnd") (and (fx>= fl 0) (fx<= fl tr)))
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (property-bench-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdTestingPropertyBenchSafetySpec. args))
