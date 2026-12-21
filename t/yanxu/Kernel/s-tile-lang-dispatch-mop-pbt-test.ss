;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Universal Multi-Backend S-Tile-Lang CLOS-MOP
;;; Linear Projection Dispatch (`kernel/s-tile-lang/dispatch-mop.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
                 dflash-splitk-linear-splits))

(export s-tile-lang-dispatch-mop-pbt-test)

(def s-tile-lang-dispatch-mop-pbt-test
  (test-suite "S-Tile-Lang CLOS-MOP Multi-Backend Linear Dispatch PBT"

    (test-case "Exact equivalence between stile-splitk-linear-splits and dflash-splitk-linear-splits"
      (for-each
        (lambda (N)
          (for-each
            (lambda (K)
              (for-each
                (lambda (g)
                  (for-each
                    (lambda (scr)
                      (for-each
                        (lambda (pk?)
                          (let ((s1 (stile-splitk-linear-splits pk? #t scr N K g))
                                (s2 (dflash-splitk-linear-splits pk? #t scr N K g)))
                            (check s1 => s2)
                            (check (and (member s1 '(1 2 4)) #t) => #t)
                            (when (fx> s1 1)
                              (check (fx<= (fx* s1 (fx* (fx* g N) 4)) scr) => #t))))
                        '(#f #t)))
                    '(0 65536 262144 1048576)))
                '(1 4 8 12 16 32)))
            '(1024 2048 2816 4096 16896)))
        '(512 2816 3072 4096 8192)))

    (test-case "Full 5-backend x 3-format x 3-regime CLOS-MOP dispatch coverage and invariants"
      (let ((backends (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
                            VulkanTileLowering. AscendTileLowering. AscendPipeTileLowering.))
            (formats  (list Q4_0PackedWeightFormat. Q4_0RawWeightFormat. Bf16NativeWeightFormat.))
            (gs       '(1 4 8 12 16 64)))
        (for-each
          (lambda (bk)
            (for-each
              (lambda (fmt)
                (for-each
                  (lambda (g)
                    (let* ((reg (resolve-tile-batch-regime g))
                           (pl  (plan-linear-dispatch bk fmt reg 2816 16896 g #t 1048576))
                           (plc (resolve-linear-dispatch-plan/cached bk fmt reg 2816 16896 g #t 1048576)))
                      (using (p pl :- tile-linear-dispatch-plan)
                        ;; Cached CLOS-MOP dispatch is bit-identical to uncached dispatch
                        (check (equal? pl plc) => #t)
                        ;; Universal N coverage & 0-ULP safety
                        (check (fx>= (fx* p.gx p.bn) 2816) => #t)
                        (check p.zero-ulp-safe? => #t)
                        ;; Backend-specific physics invariants
                        (cond
                          ((eq? bk AscendPipeTileLowering.)
                           (check p.strategy => 'npu-fractal-mmad)
                           (check p.bm => 16)
                           (check p.bn => 16)
                           (check p.threads-tg => 1)
                           (check (fx>= (fx* p.gy p.bm) g) => #t))
                          ((eq? p.format-sym 'bf16-native)
                           (check p.strategy => 'bf16-m8-striped)
                           (check p.kernel-sym => 'mg_qmm_spec_bf16_m8)
                           (check p.stripe-rows => 8)
                           (check p.threads-tg => 128))
                          ((eq? p.format-sym 'q4_0-raw)
                           (check p.strategy => 'q4-scalar)
                           (check p.kernel-sym => 'mg_dflash_q4_lin_b)
                           (check (fx>= (fx* p.gy p.bm) g) => #t))
                          ((fx<= g 16)
                           ;; Narrow-N tall-K Gemma-4 w-fc selects Split-K S=4 (`<= 1 MiB`)
                           (check p.strategy => 'q4gpu-splitk)
                           (check p.split-k => 4)
                           (check p.gy => 4)
                           (check p.reduce-sym => 'mg_splitk_reduce_f32)
                           (check p.kernel-sym => (if (fx<= g 8) 'mg_qmm_q4gpu_sk_m8 'mg_qmm_q4gpu_sk_m16)))
                          (else
                           ;; Prefill chunk (`g = 64`) selects 2D `q4gpu-2d` (`BM = 16`, `gy = 4`, `S = 1`)
                           (check p.strategy => 'q4gpu-2d)
                           (check p.split-k => 1)
                           (check p.gy => 4)
                           (check p.kernel-sym => 'mg_qmm_q4gpu_m16))))))
                  gs))
              formats))
          backends)))

    (test-case "STileLang. facade exposes formats & regimes and wide-N falls back cleanly to 2D MMA"
      (check (eq? (.@ (.@ (.@ STileLang. algebra) formats) q4-0-packed) Q4_0PackedWeightFormat.) => #t)
      (check (eq? (.@ (.@ (.@ STileLang. algebra) formats) bf16-native) Bf16NativeWeightFormat.) => #t)
      (check (eq? (.@ (.@ (.@ STileLang. algebra) regimes) small-m8) BatchSmallM8Regime.) => #t)
      (check (eq? (resolve-tile-weight-format 'q4gpu) Q4_0PackedWeightFormat.) => #t)
      (check (eq? (resolve-tile-weight-format 'bf16) Bf16NativeWeightFormat.) => #t)
      ;; Wide N = 32768 (FR-Spec LM-Head) stays on 2D `q4gpu-2d`, never Split-K
      (let ((pl (resolve-linear-dispatch-plan/cached
                  MetalTileLowering. Q4_0PackedWeightFormat. BatchSmallM8Regime.
                  32768 2816 8 #t 1048576)))
        (using (p pl :- tile-linear-dispatch-plan)
          (check p.strategy => 'q4gpu-2d)
          (check p.split-k => 1)
          (check p.gx => 512)
          (check p.gy => 1)
          (check p.kernel-sym => 'mg_qmm_q4gpu_m8))))))
