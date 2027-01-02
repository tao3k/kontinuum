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
                 dflash-splitk-linear-splits dflash-topk-splitk-count))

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
          (check p.kernel-sym => 'mg_qmm_q4gpu_m8))))

    (test-case "Full 5-backend x 3-format x 3-regime Fused GLU CLOS-MOP dispatch coverage"
      (let ((backends (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
                            VulkanTileLowering. AscendTileLowering. AscendPipeTileLowering.))
            (formats  (list Q4_0PackedWeightFormat. Q4_0RawWeightFormat. Bf16NativeWeightFormat.))
            (bds      '(1 4 8 12 16 32)))
        (for-each
          (lambda (bk)
            (for-each
              (lambda (fmt)
                (for-each
                  (lambda (bd)
                    (let* ((reg (resolve-tile-batch-regime bd))
                           (pl  (plan-glu-dispatch bk fmt reg 8448 bd))
                           (plc (resolve-glu-dispatch-plan/cached bk fmt reg 8448 bd)))
                      (using (p pl :- tile-glu-dispatch-plan)
                        (check (equal? pl plc) => #t)
                        (check (fx>= (fx* p.gx p.bn) 8448) => #t)
                        (check (fx>= (fx* p.gy p.bm) bd) => #t)
                        (check p.zero-ulp-safe? => #t)
                        (cond
                          ((eq? bk AscendPipeTileLowering.)
                           (check p.strategy => 'npu-fractal-glu)
                           (check p.bm => 16)
                           (check p.bn => 16)
                           (check p.threads-tg => 1))
                          ((eq? p.format-sym 'q4_0-packed)
                           (check p.bn => 32)
                           (check p.threads-tg => 256)
                           (if (fx<= bd 8)
                             (check p.strategy => 'q4gpu-glu-m8)
                             (check p.strategy => 'q4gpu-glu-m16)))
                          (else
                           (check p.strategy => 'q4-glu-scalar)
                           (check p.gy => bd)
                           (check p.threads-tg => 128))))))
                  bds))
              formats))
          backends)))

    (test-case "Full 5-backend Bidirectional Sliding-Window Attention CLOS-MOP dispatch and Split-K reduction exactness"
      (let ((backends (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
                            VulkanTileLowering. AscendTileLowering. AscendPipeTileLowering.))
            (topos    (list BidirSwAttnTopology. BidirFullAttnTopology.))
            (regs     (list AttnScalarRegime. AttnAmxSingleRegime. AttnAmxSplit2Regime. AttnAmxSplit4Regime.)))
        ;; Verify regime resolver matches exact DFlash priority hierarchy
        (check (eq? (resolve-tile-attn-regime #t #t 2) AttnAmxSplit4Regime.) => #t)
        (check (eq? (resolve-tile-attn-regime #t #t 1) AttnAmxSplit2Regime.) => #t)
        (check (eq? (resolve-tile-attn-regime #t #t 0) AttnAmxSingleRegime.) => #t)
        (check (eq? (resolve-tile-attn-regime #f #f 0) AttnScalarRegime.) => #t)
        (for-each
          (lambda (bk)
            (for-each
              (lambda (tp)
                (for-each
                  (lambda (rg)
                    (let* ((n-q 16) (n-kv 4) (bd 16)
                           (pl  (plan-attn-dispatch bk tp rg n-q n-kv bd))
                           (plc (resolve-attn-dispatch-plan/cached bk tp rg n-q n-kv bd)))
                      (using (p pl :- tile-attn-dispatch-plan)
                        (check (equal? pl plc) => #t)
                        (check p.zero-ulp-safe? => #t)
                        (cond
                          ((eq? bk AscendPipeTileLowering.)
                           (check p.strategy => 'npu-aic-aiv-bidir-sw)
                           (check p.gx => n-kv)
                           (check (fx>= (fx* p.gy 16) (fx* (fxquotient n-q n-kv) bd)) => #t)
                           (check p.threads-tg => 1))
                          ((eq? tp BidirFullAttnTopology.)
                           (check p.strategy => 'bidir-legacy)
                           (check p.gx => n-q)
                           (check p.gy => bd))
                          ((eq? rg AttnScalarRegime.)
                           (check p.strategy => 'bidir-sw-scalar)
                           (check (fx>= (fx* p.gx 4) n-q) => #t)
                           (check p.gy => bd))
                          ((eq? rg AttnAmxSingleRegime.)
                           (check p.strategy => 'bidir-sw-amx)
                           (check p.gx => n-kv)
                           (check (fx>= (fx* p.gy 8) (fx* (fxquotient n-q n-kv) bd)) => #t))
                          (else
                           (check p.strategy => 'bidir-sw-amx-splitk)
                           (check (and (member p.splits '(2 4)) #t) => #t)
                           (check p.gx => (fx* n-kv p.splits))
                           (check (fx>= (fx* p.gy 8) (fx* (fxquotient n-q n-kv) bd)) => #t)
                           (check (fx* p.red-gx p.red-gy) => (fx* n-q bd)))))))
                  regs))
              topos))
          backends)))

    (test-case "Full 5-backend LM-Head / FR-Spec / Split-K Top-K CLOS-MOP dispatch and equivalence"
      ;; Exact equivalence between `stile-topk-splitk-count` and `dflash-topk-splitk-count`
      (for-each
        (lambda (kfr)
          (let ((s1 (stile-topk-splitk-count kfr))
                (s2 (dflash-topk-splitk-count kfr)))
            (check s1 => s2)
            (check (and (fx>= s1 1) (fx<= s1 32)) => #t)
            (when (fx<= kfr 65536)
              (check (fx>= (fx* s1 2048) kfr) => #t))))
        '(1 512 2048 4096 16384 32768 65536 131072))
      ;; Verify mode resolver priority hierarchy
      (check (eq? (resolve-tile-lmhead-mode #t #t #t) LmHeadFullCbnMode.) => #t)
      (check (eq? (resolve-tile-lmhead-mode #f #t #t) LmHeadFrSpecQ4GpuMode.) => #t)
      (check (eq? (resolve-tile-lmhead-mode #f #f #t) LmHeadFrSpecBlkMode.) => #t)
      (check (eq? (resolve-tile-lmhead-mode #f #f #f) LmHeadFrSpecScalarMode.) => #t)
      ;; Verify STileLang. facade exposure
      (check (eq? (.@ (.@ (.@ STileLang. algebra) lmhead-modes) full-cbn) LmHeadFullCbnMode.) => #t)
      (check (eq? (.@ (.@ (.@ STileLang. algebra) lmhead-modes) frspec-q4gpu) LmHeadFrSpecQ4GpuMode.) => #t)
      ;; Exhaustive 5-backend x 4-mode x 3-regime x splitk-ready matrix
      (let ((backends (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
                            VulkanTileLowering. AscendTileLowering. AscendPipeTileLowering.))
            (modes    (list LmHeadFullCbnMode. LmHeadFrSpecQ4GpuMode.
                            LmHeadFrSpecBlkMode. LmHeadFrSpecScalarMode.))
            (bds      '(4 8 12 16 32)))
        (for-each
          (lambda (bk)
            (for-each
              (lambda (md)
                (for-each
                  (lambda (bd)
                    (for-each
                      (lambda (sk?)
                        (let* ((reg (resolve-tile-batch-regime bd))
                               (kfr (if (eq? md LmHeadFullCbnMode.) 262144 32768))
                               (cbn 4096)
                               (pl  (plan-lmhead-dispatch bk md reg kfr cbn bd sk?))
                               (plc (resolve-lmhead-dispatch-plan/cached bk md reg kfr cbn bd sk?)))
                          (using (p pl :- tile-lmhead-dispatch-plan)
                            (check (equal? pl plc) => #t)
                            (check p.zero-ulp-safe? => #t)
                            (cond
                              ((eq? bk AscendPipeTileLowering.)
                               (check p.bn => 16)
                               (check (fx>= (fx* p.proj-gx 16) kfr) => #t)
                               (check (fx>= (fx* p.proj-gy 16) bd) => #t)
                               (check p.proj-threads-tg => 1)
                               (check p.topk-strategy => 'npu-vec-topk)
                               (check (fx>= (fx* p.red-gx 16) bd) => #t))
                              ((eq? md LmHeadFullCbnMode.)
                               (check p.strategy => (if (fx<= bd 8) 'cbn-m8 'cbn-m16))
                               (check p.proj-gx => cbn)
                               (check p.proj-threads-tg => (if (fx<= bd 8) 128 256))
                               (check p.topk-strategy => 'cbn-reduce)
                               (check p.red-gx => bd)
                               (check p.mg-gx => 0))
                              (else
                               (check (fx>= (fx* p.proj-gx p.bn) kfr) => #t)
                               (check p.softcap-in-topk? => (eq? md LmHeadFrSpecQ4GpuMode.))
                               (if sk?
                                 (begin
                                   (check p.topk-strategy => 'topk-splitk)
                                   (check p.topk-splits => 16)
                                   (check p.red-gx => 16)
                                   (check p.red-gy => bd)
                                   (check p.mg-gx => bd)
                                   (check p.mg-threads-tg => 32))
                                 (begin
                                   (check p.topk-strategy => 'topk-single)
                                   (check p.topk-splits => 1)
                                   (check p.red-gx => bd)
                                   (check p.mg-gx => 0))))))))
                      '(#f #t)))
                  bds))
              modes))
          backends)))))
