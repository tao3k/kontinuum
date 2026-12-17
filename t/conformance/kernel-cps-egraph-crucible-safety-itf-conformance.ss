;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/cps-egraph-silicon-crucible.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/cps-egraph-silicon-crucible)

(include "conformance-funflow-runner.ss")

(.def (KernelCpsEgraphCrucibleSpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-cps-egraph-crucible-safety"
  source-path:          "kernel/tile-crucible/cps-egraph-silicon-crucible.ss"
  boundary-probe-id:    "kernel-cps-egraph-crucible-safety:bounds"
  concurrency-probe-id: "kernel-cps-egraph-crucible-safety:p8-storm"
  attack-probe-id:      "kernel-cps-egraph-crucible-safety:attack:bad-q4-or-sram-ovr"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((h   (cf-jint (cf-jref st "hiddenDim")))
           (f   (cf-jint (cf-jref st "ffnDim")))
           (cf  (cf-jint (cf-jref st "chunkF")))
           (nw  (cf-jint (cf-jref st "nWarps")))
           (sb  (cf-jint (cf-jref st "sramBytes")))
           (bud (cf-jint (cf-jref st "sramBudget")))
           (adm (cf-jint (cf-jref st "admittedRules")))
           (rej (cf-jint (cf-jref st "rejectedRules"))))
      (cf-assert-eq! "replay-norm-warps" (cps-normalize-n-warps nw) nw)
      (cf-assert-eq! "replay-sram-bytes" (cps-megakernel-sram-bytes h cf) sb)
      (cf-assert-false! "replay-chunked-ok" (cps-validate-chunked-config 16 h f 4 cf nw 3 16 bud))
      (let ((sat (cps-egraph-saturate-and-extract)))
        (cf-assert-eq! "replay-adm" (length (hash-ref sat 'admitted '())) adm)
        (cf-assert-eq! "replay-rej" (length (hash-ref sat 'rejected '())) rej)
        (cf-assert-true! "replay-fused" (hash-ref sat 'fused-ast? #f)))))

  boundary-check!:
  (lambda ()
    ;; 1. Canonical warp normalization into {4, 8, 16}
    (cf-assert-eq! "nw-1" (cps-normalize-n-warps 1) 4)
    (cf-assert-eq! "nw-4" (cps-normalize-n-warps 4) 4)
    (cf-assert-eq! "nw-7" (cps-normalize-n-warps 7) 4)
    (cf-assert-eq! "nw-8" (cps-normalize-n-warps 8) 8)
    (cf-assert-eq! "nw-15" (cps-normalize-n-warps 15) 8)
    (cf-assert-eq! "nw-16" (cps-normalize-n-warps 16) 16)
    (cf-assert-eq! "nw-32" (cps-normalize-n-warps 32) 16)

    ;; 2. Exact SRAM formula: (2*H + F_or_chunk + 8) * 4 & pure scheduling predicates
    (cf-assert-eq! "sram-256-512" (cps-megakernel-sram-bytes 256 512) 4128)
    (cf-assert-eq! "sram-2048-1024" (cps-megakernel-sram-bytes 2048 1024) 20512)
    (cf-assert-eq! "q4-block" +cps-q4-block-elems+ 32)
    (cf-assert-true! "warmup-pos" (cps-warmup-required? 3))
    (cf-assert-false! "warmup-zero" (cps-warmup-required? 0))
    (cf-assert-false! "warmup-neg" (cps-warmup-required? -1))
    (cf-assert-true! "psos-ok" (cps-psos-ready? 0 1 2 3))
    (cf-assert-false! "psos-bad" (cps-psos-ready? 0 -1 2 3))
    (cf-assert-eq! "speedup-2x" (cps-compute-speedup 20.0 10.0) 2.0)
    (cf-assert-eq! "speedup-zero" (cps-compute-speedup 20.0 0.0) 0.0)
    (cf-assert-eq! "speedup-nan" (cps-compute-speedup 20.0 +nan.0) 0.0)
    ;; Pure 3*L reference command-buffer op packer
    (let* ((L-test 2)
           (ops (make-u32vector (fx* (fx* L-test 3) 32) 0))
           (n-packed (cps-pack-reference-ops! ops L-test 16 256 512 1 16 10 11 12 2048 1024 '(1 2 3 4 5 6 7 8 9))))
      (cf-assert-eq! "packed-nops" n-packed 6)
      (cf-assert-eq! "packed-op0-pso" (u32vector-ref ops 0) 10)
      (cf-assert-eq! "packed-op1-pso" (u32vector-ref ops 32) 11)
      (cf-assert-eq! "packed-op2-pso" (u32vector-ref ops 64) 12)
      (cf-assert-eq! "packed-op5-pso" (u32vector-ref ops 160) 12))

    ;; 3. Fail-closed full & chunked config validators
    (cf-assert-false! "full-ok" (cps-validate-full-config 16 256 512 8 10 2 8 3 20 32768))
    (cf-assert-eq! "full-zero-B" (cps-validate-full-config 0 256 512 8 10 2 8 3 20 32768) 'invalid-geometry)
    (cf-assert-eq! "full-zero-L" (cps-validate-full-config 16 256 512 0 10 2 8 3 20 32768) 'invalid-geometry)
    (cf-assert-eq! "full-zero-cores" (cps-validate-full-config 16 256 512 8 0 2 8 3 20 32768) 'invalid-geometry)
    (cf-assert-eq! "full-neg-warmup" (cps-validate-full-config 16 256 512 8 10 2 8 -1 20 32768) 'invalid-iterations)
    (cf-assert-eq! "full-zero-meas" (cps-validate-full-config 16 256 512 8 10 2 8 0 0 32768) 'invalid-iterations)
    (cf-assert-eq! "full-bad-q4-H" (cps-validate-full-config 16 250 512 8 10 2 8 3 20 32768) 'invalid-q4-alignment)
    (cf-assert-eq! "full-bad-q4-F" (cps-validate-full-config 16 256 500 8 10 2 8 3 20 32768) 'invalid-q4-alignment)
    (cf-assert-eq! "full-sram-ovr" (cps-validate-full-config 16 4096 4096 8 10 2 8 3 20 32768) 'sram-budget-exceeded)

    (cf-assert-false! "chunked-ok" (cps-validate-chunked-config 16 2048 2048 2 1024 8 3 #f 32768))
    (cf-assert-false! "chunked-ok-tgs" (cps-validate-chunked-config 16 2048 2048 2 1024 8 3 8 32768))
    (cf-assert-eq! "chunked-bad-tgs" (cps-validate-chunked-config 16 2048 2048 2 1024 8 3 0 32768) 'invalid-geometry)
    (cf-assert-eq! "chunked-zero-iters" (cps-validate-chunked-config 16 2048 2048 2 1024 8 0 #f 32768) 'invalid-iterations)
    (cf-assert-eq! "chunked-cf-gt-F" (cps-validate-chunked-config 16 256 512 2 1024 8 3 #f 32768) 'invalid-q4-alignment)
    (cf-assert-eq! "chunked-bad-cf" (cps-validate-chunked-config 16 256 512 2 300 8 3 #f 32768) 'invalid-q4-alignment)
    (cf-assert-eq! "chunked-sram-ovr" (cps-validate-chunked-config 16 4096 4096 2 2048 8 3 #f 32768) 'sram-budget-exceeded)

    ;; 4. Live entrypoints fail-closed before touching Metal when config invalid
    (let ((r1 (run-cps-megakernel-metal-eval 16 250 512 8 10 2 8 1 1))
          (r2 (run-chunked-cps-megakernel-metal-eval B: 16 H: 4096 F: 4096 L: 2 chunk-f: 2048 n-warps: 8 iters: 1))
          (r3 (evolve-cps-megakernel-on-device! 0 256 512 8 10)))
      (cf-assert-false! "run-full-rejects-q4" (hash-ref r1 'ok? #t))
      (cf-assert-eq! "run-full-reason" (hash-ref r1 'reason #f) 'invalid-q4-alignment)
      (cf-assert-false! "run-chunked-rejects-sram" (hash-ref r2 'ok? #t))
      (cf-assert-eq! "run-chunked-reason" (hash-ref r2 'reason #f) 'sram-budget-exceeded)
      (cf-assert-false! "evolve-rejects-geom" (hash-ref r3 'ok? #t))
      (cf-assert-eq! "evolve-reason" (hash-ref r3 'reason #f) 'invalid-geometry))

    ;; 5. Single-pass 0-ULP E-Graph saturation & fail-closed Pareto winner selection
    (let ((sat (cps-egraph-saturate-and-extract +cps-egraph-default-proposals+)))
      (cf-assert-eq! "sat-adm-count" (length (hash-ref sat 'admitted '())) 2)
      (cf-assert-eq! "sat-rej-count" (length (hash-ref sat 'rejected '())) 2)
      (cf-assert-true! "sat-merges-pos" (fx> (hash-ref sat 'sat-merges 0) 0))
      (cf-assert-true! "sat-fused" (hash-ref sat 'fused-ast? #f))
      (cf-assert-eq! "sat-frontier" (hash-ref sat 'frontier '()) +cps-fused-schedule-frontier+))

    (let* ((e-bad-zero (hash (ok? #t) (zero-ulp? #t) (cps-us 0.0) (id 'zero)))
           (e-bad-nan  (hash (ok? #t) (zero-ulp? #t) (cps-us +nan.0) (id 'nan)))
           (e-bad-ulp  (hash (ok? #t) (zero-ulp? #f) (cps-us 1.0) (id 'ulp)))
           (e-slow     (hash (ok? #t) (zero-ulp? #t) (cps-us 42.5) (id 'slow)))
           (e-fast     (hash (ok? #t) (zero-ulp? #t) (cps-us 18.25) (id 'fast)))
           (sel        (cps-select-pareto-winner (list e-bad-zero e-bad-nan e-bad-ulp e-slow e-fast))))
      (cf-assert-eq! "pareto-winner" (hash-ref (car sel) 'id #f) 'fast)
      (cf-assert-eq! "pareto-cert-count" (cdr sel) 2))

    (let ((empty-sel (cps-select-pareto-winner (list (hash (ok? #f) (zero-ulp? #t) (cps-us 1.0))))))
      (cf-assert-false! "pareto-none" (car empty-sel))
      (cf-assert-eq! "pareto-none-cnt" (cdr empty-sel) 0))

    ;; 6. POO Crucible object identity & slots
    (cf-assert-eq! "crucible-id" (.@ CpsEgraphSiliconCrucible. identity)
                   'kernel/tile-crucible/cps-egraph-silicon-crucible))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((w (cps-normalize-n-warps (fx+ 1 (fxmodulo (fx+ tid iter) 20))))
           (sb (cps-megakernel-sram-bytes 256 512))
           (sat (cps-egraph-saturate-and-extract)))
      (cf-assert-true! "w-nw" (or (fx= w 4) (fx= w 8) (fx= w 16)))
      (cf-assert-eq! "w-sb" sb 4128)
      (cf-assert-true! "w-fused" (hash-ref sat 'fused-ast? #f))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((h   (cf-jint (cf-jref final-st "hiddenDim")))
           (f   (cf-jint (cf-jref final-st "ffnDim")))
           (cf  (cf-jint (cf-jref final-st "chunkF")))
           (nw  (cf-jint (cf-jref final-st "nWarps")))
           (bud (cf-jint (cf-jref final-st "sramBudget"))))
      (cf-assert-true! "attack-bad-full" (symbol? (cps-validate-full-config 16 h f 4 10 2 nw 1 1 bud)))
      (cf-assert-true! "attack-bad-chunked" (symbol? (cps-validate-chunked-config 16 h f 4 cf nw 1 #f bud)))
      (cf-assert-false! "attack-run-rejects" (hash-ref (run-cps-megakernel-metal-eval 16 h f 4 10 2 nw 1 1) 'ok? #t)))))

(def (main . args)
  (conformance-funflow-main! KernelCpsEgraphCrucibleSpec. args))
