;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-schedule/tile-dispatch-solver.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ force-object)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def %test-profile
  (.o name: 'apple8-m2pro-test
      bandwidth-gbps: 200
      l2-bandwidth-gbps: 600
      mma-tflops-x10: 68
      simd-tflops-x10: 34
      mma-stage-overhead-us: 2
      mem-compute-overlap-pct: 40
      core-sram-bytes: 32768
      compute-units: 16
      min-tgs-per-core: 2
      fp16-mma-2x?: #t
      max-live-mma-tiles: 16
      async-blit-us: 15
      recur-replay-base-us: 120))

(def %test-desc-good
  (make-algebraic-tile-descriptor
    'test-tile-feat 'test-tile-impl 'coalesced-narrow-mma
    'gemm 'q4_0 "test_q4_gemm_fp32"
    16 64 64 128
    min-batch: 1 max-batch: 64
    requires-half-staging?: #t
    uses-matrix-engine?: #t
    accumulator-precision: 'fp32-zero-ulp
    staged-weights: 1
    warps-per-tg: 4
    operand-a-reuse: 2))

(def %test-desc-sram-oversize
  (make-tile-kernel-descriptor
    'oversize-feat 'oversize-impl 'coalesced-narrow-mma
    'gemm 'q4_0 "oversize_sram_tile"
    16 64 64 64 0 1 128 4 65536 4 'fp32-zero-ulp 2 'multi-pass-tiled 1 64 #t #t))

(def %test-desc-fp16-body
  (make-tile-kernel-descriptor
    'fp16-feat 'fp16-impl 'coalesced-narrow-mma
    'gemm 'q4_0 "fp16_body_tile"
    16 64 64 64 0 1 128 4 8192 4 'fp16-high-throughput 2 'multi-pass-tiled 1 64 #t #t))

(.def (TileDispatchSolverSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "tile-dispatch-solver-admissibility-and-pareto-safety"
  source-path:          "kernel/tile-schedule/tile-dispatch-solver.ss"
  boundary-probe-id:    "tile-dispatch-solver-admissibility-and-pareto-safety:calibration-dim-sram-vsync-penalty-and-wave-bounds"
  concurrency-probe-id: "tile-dispatch-solver-admissibility-and-pareto-safety:concurrent-8thread-pareto-solve-and-cache-storm"
  attack-probe-id:      "tile-dispatch-solver-admissibility-and-pareto-safety:attack:nonpos-dim-nan-calibration-or-sram-overflow-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((b  (cf-jint (cf-jref st "batchB")))
           (n  (cf-jint (cf-jref st "dimN")))
           (k  (cf-jint (cf-jref st "dimK")))
           (su (cf-jint (cf-jref st "sliceUs")))
           (r0 (cf-jbool (cf-jref st "require0UlpBody")))
           (plan (solve-tile-dispatch-plan-for-catalog
                   %test-profile 'replay-cat (list %test-desc-good %test-desc-sram-oversize %test-desc-fp16-body)
                   +default-tile-solver-calibration+ 'gemm 'q4_0 b n k #t r0))
           (vs   (solve-vsync-microquantum-plan %test-profile 'gemm 'q4_0 b n k su 60 1 16 #t r0)))
      (cf-assert-true! "replay-plan-exists" (tile-dispatch-plan? plan))
      (cf-assert-true! "replay-sram-bounded" (fx<= (tile-dispatch-plan-sram-bytes plan) 32768))
      (cf-assert-true! "replay-grid-pos" (fx> (tile-dispatch-plan-grid-y plan) 0))
      (cf-assert-true! "replay-vsync-alist" (and (pair? vs) (pair? (assq 'slice-us vs))))))

  boundary-check!:
  (lambda ()
    ;; 1. Calibration validation & finite positive latency prediction
    (cf-assert-true! "cal-default-ok" (tile-solver-calibration-valid? +default-tile-solver-calibration+))
    (cf-assert-false! "cal-zero-rej" (tile-solver-calibration-valid? (make-tile-solver-calibration 0.0 0.78 1.03)))
    (cf-assert-false! "cal-neg-rej" (tile-solver-calibration-valid? (make-tile-solver-calibration 0.88 -0.1 1.03)))
    (cf-assert-false! "cal-nan-rej" (tile-solver-calibration-valid? (make-tile-solver-calibration 0.88 0.78 +nan.0)))
    (cf-assert-false! "cal-inf-rej" (tile-solver-calibration-valid? (make-tile-solver-calibration +inf.0 0.78 1.03)))
    (let ((us (tile-descriptor-predict-us %test-desc-good %test-profile 8 512 512)))
      (cf-assert-true! "predict-finite-pos" (and (flonum? us) (finite? us) (fl> us 0.0))))
    (cf-assert-rejects! "predict-b0-rej" (lambda () (tile-descriptor-predict-us %test-desc-good %test-profile 0 512 512)))
    (cf-assert-rejects! "predict-n0-rej" (lambda () (tile-descriptor-predict-us %test-desc-good %test-profile 8 0 512)))
    (cf-assert-rejects! "predict-k0-rej" (lambda () (tile-descriptor-predict-us %test-desc-good %test-profile 8 512 -4)))
    (cf-assert-rejects! "predict-bad-cal-rej"
      (lambda () (tile-descriptor-predict-us %test-desc-good %test-profile 8 512 512 (make-tile-solver-calibration -1.0 0.8 1.0))))

    ;; 2. Admissibility guards (batch, SRAM, 0-ULP custody)
    (cf-assert-true! "adm-good" (tile-descriptor-admissible? %test-desc-good %test-profile 'gemm 'q4_0 8 #t #t))
    (cf-assert-false! "adm-b0-rej" (tile-descriptor-admissible? %test-desc-good %test-profile 'gemm 'q4_0 0 #t #t))
    (cf-assert-false! "adm-sram-ovr" (tile-descriptor-admissible? %test-desc-sram-oversize %test-profile 'gemm 'q4_0 8 #t #t))
    (cf-assert-false! "adm-fp16-0ulp-rej" (tile-descriptor-admissible? %test-desc-fp16-body %test-profile 'gemm 'q4_0 8 #t #t))
    (cf-assert-true! "adm-fp16-fast-ok" (tile-descriptor-admissible? %test-desc-fp16-body %test-profile 'gemm 'q4_0 8 #t #f))

    ;; 3. Catalog solver & fail-closed guards
    (let ((sol (solve-tile-dispatch-plan-for-catalog
                 %test-profile 'unit-cat (list %test-desc-sram-oversize %test-desc-good)
                 +default-tile-solver-calibration+ 'gemm 'q4_0 16 1024 1024 #t #t)))
      (cf-assert-true! "cat-sol-ok" (tile-dispatch-plan? sol))
      (cf-assert-eq! "cat-sol-pso" (tile-dispatch-plan-pso-name sol) "test_q4_gemm_fp32"))
    (cf-assert-false! "cat-b0-none"
      (solve-tile-dispatch-plan-for-catalog %test-profile 'unit-cat (list %test-desc-good) +default-tile-solver-calibration+ 'gemm 'q4_0 0 256 256))
    (cf-assert-rejects! "solve-plan-b0" (lambda () (solve-tile-dispatch-plan %test-profile 'gemm 'q4_0 0 256 256)))
    (cf-assert-rejects! "cat-empty-id"
      (lambda () (solve-tile-dispatch-plan-for-catalog %test-profile '|| (list %test-desc-good) +default-tile-solver-calibration+ 'gemm 'q4_0 8 256 256)))
    (cf-assert-rejects! "cat-bad-descs"
      (lambda () (solve-tile-dispatch-plan-for-catalog %test-profile 'bad-cat '(not-a-desc) +default-tile-solver-calibration+ 'gemm 'q4_0 8 256 256)))

    ;; 4. Recurrent policy, CAKE static penalty, VSync & CPS wave guards
    (cf-assert-eq! "recur-snap" (select-recurrent-commit-policy %test-profile) 'async-snapshot-zero-replay)
    (cf-assert-true! "prefer-snap" (profile-prefer-snap-over-ro-gdn? %test-profile))
    (cf-assert-true! "cake-reject-inf"
      (fl= (tile-resource-static-penalty
             (make-c-tree-resource-report #f '(hazard) 'sram 0 0 #f 0 '() 0 0 0.0 #f #f #f))
           +inf.0))
    (cf-assert-true! "cake-nan-rho-inf"
      (fl= (tile-resource-static-penalty
             (make-c-tree-resource-report #t '() 'balanced 8192 40 #f 2 '() 16 4 +nan.0 #f #f #f))
           +inf.0))
    (cf-assert-true! "cake-neg-rho-inf"
      (fl= (tile-resource-static-penalty
             (make-c-tree-resource-report #t '() 'balanced 8192 40 #f 2 '() 16 4 -0.5 #f #f #f))
           +inf.0))
    (cf-assert-rejects! "vsync-zero-slice"
      (lambda () (solve-vsync-microquantum-plan %test-profile 'gemm 'q4_0 4 256 256 0 60 1 16)))
    (cf-assert-rejects! "vsync-neg-ovh"
      (lambda () (solve-vsync-microquantum-plan %test-profile 'gemm 'q4_0 4 256 256 1200 -1 1 16)))
    (let* ((ast  '(tile-mma-ordered spine-0 row-major
                    (tile-load act row-major 24 4096)
                    (tile-load wgt row-major 20 4096)
                    32 8192))
           (wave (solve-cps-megakernel-wave-plan %test-profile ast 2 #f #t 1 64 1200 -1))
           (mk   (cdr (assq 'megakernel wave))))
      (cf-assert-true! "cps-wave-admitted" (.@ mk admitted?))
      (cf-assert-eq! "cps-launched-tgs" (.@ mk launched-threadgroups) 32)
      (cf-assert-eq! "cps-max-res-slots" (.@ mk max-resident-slots) 32))
    (cf-assert-rejects! "cps-zero-kres"
      (lambda () (solve-cps-megakernel-wave-plan %test-profile '(mma x w) 0 #f #t 1 64 1200 -1)))
    (cf-assert-rejects! "cps-neg-epoch"
      (lambda () (solve-cps-megakernel-wave-plan %test-profile '(mma x w) 2 #f #t -1 64 1200 -1))))

  worker-setup:
  (lambda ()
    (force-object %test-profile)
    #t)

  worker-step!:
  (lambda (_ctx _w i)
    (let* ((b (if (fx= (fxmodulo i 2) 0) 4 16))
           (sol (solve-tile-dispatch-plan-for-catalog
                  %test-profile 'conc-cat (list %test-desc-good %test-desc-sram-oversize)
                  +default-tile-solver-calibration+ 'gemm 'q4_0 b 512 512 #t #t)))
      (cf-assert-true! "conc-plan-ok" (tile-dispatch-plan? sol))
      (cf-assert-true! "conc-sram-ok" (fx<= (tile-dispatch-plan-sram-bytes sol) 32768))
      (cf-assert-true! "conc-b0-rej" (cf-rejects-error? (lambda () (solve-tile-dispatch-plan %test-profile 'gemm 'q4_0 0 256 256))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((b  (cf-jint (cf-jref final-st "batchB")))
          (n  (cf-jint (cf-jref final-st "dimN")))
          (k  (cf-jint (cf-jref final-st "dimK")))
          (sr (cf-jint (cf-jref final-st "tileSramBytes")))
          (su (cf-jint (cf-jref final-st "sliceUs")))
          (us (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx<= b 0) (fx<= n 0) (fx<= k 0) (fx> sr 32768) (fx<= su 0))
        (cf-assert-rejects! "attack-nonpos-dim"
          (lambda () (solve-tile-dispatch-plan %test-profile 'gemm 'q4_0 b n k)))
        (cf-assert-false! "attack-sram-overflow"
          (tile-descriptor-admissible? %test-desc-sram-oversize %test-profile 'gemm 'q4_0 8 #t #t))
        (cf-assert-rejects! "attack-zero-slice"
          (lambda () (solve-vsync-microquantum-plan %test-profile 'gemm 'q4_0 4 256 256 su 60 1 16)))))))

(def (main . args)
  (conformance-funflow-main! TileDispatchSolverSafetySpec. args))
