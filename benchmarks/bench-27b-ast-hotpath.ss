#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 27B Main-Battlefield Pure-AST Hot-Path Benchmark:
;;;   Measures ALL 5 pure Scheme S-expr AST promoted Norm+Hadamard kernels on
;;;   exact `Ternary-Bonsai-2.5-27B` (64L = 48 GDN + 16 GQA, T=1) and
;;;   `Looped-Qwen3.8-27B` (96L, T=3) tensor dimensions:
;;;     - `rmsnorm_fwht_f32`:          H=5120,  blk=1024 (  1x/tok T=1,   1x/tok T=3)
;;;     - `residual_rmsnorm_fwht_f32`: H=5120,  blk=1024 (127x/tok T=1, 191x/tok T=3)
;;;     - `gdn_v_perm_fwht_f32`:       W=4096,  blk=1024 ( 48x/tok T=1,  72x/tok T=3)
;;;     - `fwht_f32` (FFN w_down):     W=17408, blk=1024 ( 64x/tok T=1,  96x/tok T=3)
;;;     - `fwht_f32` (GQA o_proj):     W=6144,  blk=1024 ( 16x/tok T=1,  24x/tok T=3)
;;;     - `fwht_f32` (embed inv=1):    W=5120,  blk=1024 (  1x/tok T=1,   1x/tok T=3)
;;;     - `head_rmsnorm_f32` (Q/K):    d=256,   nH=24    ( 32x/tok T=1,  48x/tok T=3)
;;;   Total: 289/289 (T=1) & 433/433 (T=3) Norm+Hadamard dispatches/token!

(import :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/runtime/evolution/device-eval-adapter)

(export main)

(def (%fmt2 x)
  (/ (round (* x 100.0)) 100.0))

(def (%insert x ys)
  (cond ((null? ys) (list x))
        ((<= x (car ys)) (cons x ys))
        (else (cons (car ys) (%insert x (cdr ys))))))

(def (%median xs)
  (let lp ((rem xs) (acc '()))
    (if (null? rem)
      (exact->inexact (list-ref acc (quotient (length acc) 2)))
      (lp (cdr rem) (%insert (car rem) acc)))))

(def (bench-shape op sk dim batch n-t1 n-t3 label)
  (using (k sk :- staged-msl-kernel)
    ;; Warmup 1 isolated call + median of 5 clean isolated Metal GPU timings (filters DVFS wakeup spikes)
    (let ((w0 (run-isolated-metal-eval op k.msl-source k.fn-name dim batch 20)))
      (unless (eq? (hash-get w0 "exact_0ulp") #t)
        (error "27B hot-path kernel FAILED 0-ULP qualification!" label w0)))
    (let lp ((i 0) (bs '()) (cs '()))
      (if (< i 5)
        (let ((r (run-isolated-metal-eval op k.msl-source k.fn-name dim batch 20)))
          (unless (eq? (hash-get r "exact_0ulp") #t)
            (error "27B hot-path kernel FAILED 0-ULP on trial!" label i r))
          (lp (+ i 1)
              (cons (or (hash-get r "baseline_us") 0) bs)
              (cons (or (hash-get r "candidate_us") 0) cs)))
        (let* ((med-b (%median bs))
               (med-c (%median cs))
               (spd   (if (> med-c 0.0) (/ med-b med-c) 1.0))
               (t1-b  (/ (* med-b n-t1) 1000.0))
               (t1-c  (/ (* med-c n-t1) 1000.0))
               (t3-b  (/ (* med-b n-t3) 1000.0))
               (t3-c  (/ (* med-c n-t3) 1000.0)))
          (displayln "  [" label "] B=" batch " dim=" dim
                     " 0ulp=#t base_us=" (%fmt2 med-b)
                     " ast_us=" (%fmt2 med-c)
                     " speedup=" (%fmt2 spd) "x"
                     " | T1(" n-t1 "x)=" (%fmt2 t1-b) "->" (%fmt2 t1-c) "ms"
                     " | T3(" n-t3 "x)=" (%fmt2 t3-b) "->" (%fmt2 t3-c) "ms")
          (list t1-b t1-c t3-b t3-c))))))

(def (main . _args)
  (displayln "=== STAGE IX 27B MAIN-BATTLEFIELD PURE-AST METAL HOT-PATH BENCHMARK (Apple M2 Pro) ===")
  (for-each
    (lambda (batch)
      (displayln "--- Batch B=" batch " ---")
      (let* ((rows
               (list
                 (bench-shape "rmsnorm_fwht_f32"          (stage-msl-rmsnorm-fwht-fused 5120 1024)          5120  batch   1   1 "rmsnorm_fwht_H5120")
                 (bench-shape "residual_rmsnorm_fwht_f32" (stage-msl-residual-rmsnorm-fwht-fused 5120 1024) 5120  batch 127 191 "res_rmsnorm_fwht_H5120")
                 (bench-shape "gdn_v_perm_fwht_f32"       (stage-msl-gdn-v-perm-fwht-fused 4096 1024)       4096  batch  48  72 "gdn_v_perm_fwht_W4096")
                 (bench-shape "fwht_f32"                  (stage-msl-fwht-f32 17408 1024)                  17408  batch  64  96 "fwht_FFN_F17408")
                 (bench-shape "sigmoid_gate_fwht_f32"     (stage-msl-sigmoid-gate-fwht-fused 6144 1024)     6144  batch  16  24 "sig_gate_fwht_Q6144")
                 (bench-shape "fwht_f32"                  (stage-msl-fwht-f32 5120 1024)                    5120  batch   1   1 "fwht_EMB_H5120")
                 (bench-shape "head_rmsnorm_f32"          (stage-msl-head-rmsnorm-f32 256)                   256  batch  32  48 "head_rmsnorm_D256")))
             (t1-b (apply + (map car rows)))
             (t1-c (apply + (map cadr rows)))
             (t3-b (apply + (map caddr rows)))
             (t3-c (apply + (map cadddr rows))))
        (displayln "  [27B-TOTAL B=" batch "]"
                   " T1(64L,289x): " (%fmt2 t1-b) " -> " (%fmt2 t1-c) " ms/tok"
                   " (saved " (%fmt2 (- t1-b t1-c)) " ms, " (%fmt2 (/ t1-b t1-c)) "x)"
                   " | T3(96L,433x): " (%fmt2 t3-b) " -> " (%fmt2 t3-c) " ms/tok"
                   " (saved " (%fmt2 (- t3-b t3-c)) " ms, " (%fmt2 (/ t3-b t3-c)) "x)")))
    '(1 8 32))
  (displayln "BENCH_27B_AST_HOTPATH_ALL_OK"))
