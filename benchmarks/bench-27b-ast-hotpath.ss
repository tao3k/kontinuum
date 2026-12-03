#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 27B Main-Battlefield Pure-AST Hot-Path Benchmark:
;;;   Measures ALL 4 pure Scheme S-expr AST promoted Hadamard+Norm kernels on
;;;   exact `Ternary-Bonsai-2.5-27B` (64L = 48 GDN + 16 GQA, T=1) and
;;;   `Looped-Qwen3.8-27B` (96L, T=3) tensor dimensions:
;;;     - `rmsnorm_fwht_f32`:          H=5120,  blk=1024 (  1x/tok T=1,   1x/tok T=3)
;;;     - `residual_rmsnorm_fwht_f32`: H=5120,  blk=1024 (127x/tok T=1, 191x/tok T=3)
;;;     - `gdn_v_perm_fwht_f32`:       W=4096,  blk=1024 ( 48x/tok T=1,  72x/tok T=3)
;;;     - `fwht_f32` (FFN w_down):     W=17408, blk=1024 ( 64x/tok T=1,  96x/tok T=3)
;;;     - `fwht_f32` (GQA o_proj):     W=6144,  blk=1024 ( 16x/tok T=1,  24x/tok T=3)
;;;     - `fwht_f32` (embed inv=1):    W=5120,  blk=1024 (  1x/tok T=1,   1x/tok T=3)
;;;   Total: 257/257 (T=1) & 385/385 (T=3) Hadamard+Norm dispatches/token!

(import :tao3k/kontinuum/kernel/tile-pipeline/msl-staging
        :tao3k/kontinuum/runtime/evolution/engine)

(export main)

(def (%fmt2 x)
  (/ (round (* x 100.0)) 100.0))

(def (bench-shape op sk dim batch n-t1 n-t3 label)
  (using (k sk :- staged-msl-kernel)
    ;; Warmup 1 isolated call + average 3 clean isolated Metal GPU timings
    (let ((w0 (run-isolated-metal-eval op k.msl-source k.fn-name dim batch 20)))
      (unless (eq? (hash-get w0 "exact_0ulp") #t)
        (error "27B hot-path kernel FAILED 0-ULP qualification!" label w0)))
    (let lp ((i 0) (sum-b 0) (sum-c 0))
      (if (< i 3)
        (let ((r (run-isolated-metal-eval op k.msl-source k.fn-name dim batch 20)))
          (unless (eq? (hash-get r "exact_0ulp") #t)
            (error "27B hot-path kernel FAILED 0-ULP on trial!" label i r))
          (lp (+ i 1)
              (+ sum-b (or (hash-get r "baseline_us") 0))
              (+ sum-c (or (hash-get r "candidate_us") 0))))
        (let* ((avg-b (/ (exact->inexact sum-b) 3.0))
               (avg-c (/ (exact->inexact sum-c) 3.0))
               (spd   (if (> avg-c 0.0) (/ avg-b avg-c) 1.0))
               (t1-b  (/ (* avg-b n-t1) 1000.0))
               (t1-c  (/ (* avg-c n-t1) 1000.0))
               (t3-b  (/ (* avg-b n-t3) 1000.0))
               (t3-c  (/ (* avg-c n-t3) 1000.0)))
          (displayln "  [" label "] B=" batch " dim=" dim
                     " 0ulp=#t base_us=" (%fmt2 avg-b)
                     " ast_us=" (%fmt2 avg-c)
                     " speedup=" (%fmt2 spd) "x"
                     " | T1(" n-t1 "x)=" (%fmt2 t1-b) "->" (%fmt2 t1-c) "ms"
                     " | T3(" n-t3 "x)=" (%fmt2 t3-b) "->" (%fmt2 t3-c) "ms")
          (list t1-b t1-c t3-b t3-c))))))

(def (main . _args)
  (displayln "=== STAGE VII 27B MAIN-BATTLEFIELD PURE-AST METAL HOT-PATH BENCHMARK (Apple M2 Pro) ===")
  (for-each
    (lambda (batch)
      (displayln "--- Batch B=" batch " ---")
      (let* ((rows
               (list
                 (bench-shape "rmsnorm_fwht_f32"          (stage-msl-rmsnorm-fwht-fused 5120 1024)          5120  batch   1   1 "rmsnorm_fwht_H5120")
                 (bench-shape "residual_rmsnorm_fwht_f32" (stage-msl-residual-rmsnorm-fwht-fused 5120 1024) 5120  batch 127 191 "res_rmsnorm_fwht_H5120")
                 (bench-shape "gdn_v_perm_fwht_f32"       (stage-msl-gdn-v-perm-fwht-fused 4096 1024)       4096  batch  48  72 "gdn_v_perm_fwht_W4096")
                 (bench-shape "fwht_f32"                  (stage-msl-fwht-f32 17408 1024)                  17408  batch  64  96 "fwht_FFN_F17408")
                 (bench-shape "fwht_f32"                  (stage-msl-fwht-f32 6144 1024)                    6144  batch  16  24 "fwht_GQA_Q6144")
                 (bench-shape "fwht_f32"                  (stage-msl-fwht-f32 5120 1024)                    5120  batch   1   1 "fwht_EMB_H5120")))
             (t1-b (apply + (map car rows)))
             (t1-c (apply + (map cadr rows)))
             (t3-b (apply + (map caddr rows)))
             (t3-c (apply + (map cadddr rows))))
        (displayln "  [27B-TOTAL B=" batch "]"
                   " T1(64L,257x): " (%fmt2 t1-b) " -> " (%fmt2 t1-c) " ms/tok"
                   " (saved " (%fmt2 (- t1-b t1-c)) " ms, " (%fmt2 (/ t1-b t1-c)) "x)"
                   " | T3(96L,385x): " (%fmt2 t3-b) " -> " (%fmt2 t3-c) " ms/tok"
                   " (saved " (%fmt2 (- t3-b t3-c)) " ms, " (%fmt2 (/ t3-b t3-c)) "x)")))
    '(1 8 32))
  (displayln "BENCH_27B_AST_HOTPATH_ALL_OK"))
