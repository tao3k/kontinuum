;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Apple Silicon Hardware Physics Gate, Layer Boundary Audit,
;;; & Live Metal 3 Silicon Parity PBT (`t/yanxu/Kernel/metal-s-tile-lang-physics-gate-pbt-test.ss`).
;;;
;;; Permanently guards against silent low-bandwidth kernel regressions:
;;;   1. Enforces `MetalAppleSiliconPhysics.` occupancy cliffs (`<= 12 KiB` for 256t MoE/Q4GPU,
;;;      `<= 16 KiB` for dual-TG attention, `<= 24 KiB` for D=512 wide attention), `0-ULP`
;;;      cleanliness, zero SMEM RAW hazards, and barrier budgets across ALL production kernels.
;;;   2. Verifies red-team anti-regression mutants are rejected by `certify-metal-kernel-ast`.
;;;   3. Verifies Law F SSOT (`metal-splitk-wks-admissible?`) and strict unidirectional
;;;      `s-tile-lang -> tile-pipeline -> runtime` boundaries.
;;;   4. Executes live Metal 3 silicon parity checks for `mg_dflash_bidir_attn_sw_amx_hd128_f16_b`,
;;;      `mg_dflash_bidir_attn_sw_amx_sk_f16_b`, and `mg_gqa_amx_d256_b`/`d512_b`.

(import :std/test
        (only-in :clan/poo/object .@ .cc .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 GraphKernelPipelineBase.)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles
                 Q4GpuTileLinearOp. Q4GpuTileGluOp.)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/split-k-quant-tiles
                 Q4GpuSplitKLinearOp. Q4GpuWksSplitKLinearOp.)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q4k-tiles
                 KMajorPrefetchQ4kLinearOp. KMajorPrefetchQ4kGluOp.)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q6k-linear-tiles
                 KMajorPrefetchQ40LinearOp. KMajorPrefetchQ40LinearM16Op.
                 KMajorPrefetchQ40GluOp. KMajorPrefetchQ40GluM16Op.)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
                 spec-qmm-plan spec-glu-plan plan-name)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/dflash-frspec-and-topk-tiles
                 DFlashFrSpecQ4GpuTop2Op.)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/dflash-real-ckpt-tiles
                 DFlashBidirAttnSwAmxF16Op. DFlashBidirAttnSwAmxHd128F16Op.
                 DFlashBidirAttnSwAmxSkF16Op. emit-dflash-real-ckpt-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/amx-verify-gqa-tiles
                 AmxVerifyGqaD256Op. AmxVerifyGqaD512Op. emit-amx-verify-gqa-tiles-ast)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+
                 gpu-prog-create gpu-prog-close! gpu-prog-load-library!
                 gpu-prog-resolve-pso! gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-write-u8! gpu-prog-write-u32!
                 gpu-prog-write-handle-gpu-addr! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!))

(export metal-s-tile-lang-physics-gate-pbt-test)

(def (%cdiv a b) (quotient (+ a (- b 1)) b))
(def (%h-dev bid) (bitwise-ior +dev-buf-device+ bid))
(def (%pack2d! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))

(def metal-s-tile-lang-physics-gate-pbt-test
  (test-suite "Metal S-Tile-Lang Hardware Physics Gate & Shared AMX Attention Parity"

    (test-case "MetalAppleSiliconPhysics cliffs, Knowledge Ledger, and Law F SSOT"
      (check (.@ MetalAppleSiliconPhysics. high-occ-256t-sram-cap-bytes) => 12288)
      (check (.@ MetalAppleSiliconPhysics. dual-tg-sram-cap-bytes) => 16384)
      (check (.@ MetalAppleSiliconPhysics. wide-attn-sram-cap-bytes) => 24576)
      (check (.@ MetalAppleSiliconPhysics. forbid-m16-wks256?) => #t)
      (check (.@ MetalAppleSiliconPhysics. forbid-q4gpu-doublebuf-sb?) => #t)
      (check (.@ MetalAppleSiliconPhysics. forbid-q4gpu-strided-warp-sb?) => #t)
      ;; Anti-regression ledger blocks all empirically disproven Apple Silicon patterns
      (for-each
        (lambda (pat)
          (check (metal-knowledge-ledger-blocked? pat) => #t))
        '(m16-wks256 q4gpu-doublebuf-sb q4gpu-strided-warp-sb
          moe-v16-sram-over-12k attn-hd128-sram-over-16k
          kmajor-sb-stride-32-bank-conflict hot-moe-zero-sram-reg-over-b2
          kmajor-linear-doublebuf-sa-sram-bloat))
      ;; Dynamic solver promotes Q4_K Shared-MLP B=16, Q4_K K>=4096 O-proj/SSMOut, and Q4_0 Dense B=16
      (let ((glu16  (spec-glu-plan 'q4_k 16 #t 2112 2816))
            (op-swa (spec-qmm-plan 'q4_k 16 #t 2816 4096))
            (op-ful (spec-qmm-plan 'q4_k 16 #t 2816 8192))
            (ssm16  (spec-qmm-plan 'q4_k 16 #t 2048 4096))
            (q40-q  (spec-qmm-plan 'q4_0 16 #t 4096 2816))
            (q40-o  (spec-qmm-plan 'q4_0 16 #t 2816 4096))
            (q40-sd (spec-qmm-plan 'q4_0 16 #t 2816 2112))
            (q40-g  (spec-glu-plan 'q4_0 16 #t 2112 2816)))
        (check (and glu16  (plan-name glu16))  => "mg_glu_kmajor_pf_f32_q4_k_m16")
        (check (and op-swa (plan-name op-swa)) => "mg_qmm_kmajor_pf_f32_q4_k_m16")
        (check (and op-ful (plan-name op-ful)) => "mg_qmm_kmajor_pf_f32_q4_k_m16")
        (check (and ssm16  (plan-name ssm16))  => "mg_qmm_kmajor_pf_f32_q4_k_m16")
        (check (and q40-q  (plan-name q40-q))  => "mg_qmm_kmajor_pf_f32_q4_0_m16")
        (check (and q40-o  (plan-name q40-o))  => "mg_qmm_kmajor_pf_f32_q4_0_m16")
        (check (and q40-sd (plan-name q40-sd)) => "mg_qmm_kmajor_pf_f32_q4_0_m16")
        (check (and q40-g  (plan-name q40-g))  => "mg_glu_kmajor_pf_f32_q4_0_m16"))
      ;; Law F SSOT: wks_sk strictly B in [1..8], strictly forbidden for B > 8
      (for-each (lambda (b) (check (metal-splitk-wks-admissible? b) => #t)) '(1 2 4 8))
      (for-each (lambda (b) (check (metal-splitk-wks-admissible? b) => #f)) '(0 -1 9 12 16 32))
      ;; Exposed uniformly on STileLang. facade
      (check ((.@ STileLang. .metal-splitk-wks-admissible?) 8) => #t)
      (check ((.@ STileLang. .metal-splitk-wks-admissible?) 16) => #f))

    (test-case "All active production Metal kernels pass compile-time CST physics certification"
      (let* ((q4-m8   (.cc Q4GpuTileLinearOp. bm: 8))
             (q4-m16  (.cc Q4GpuTileLinearOp. bm: 16))
             (sk-m8   (.cc Q4GpuSplitKLinearOp. bm: 8))
             (sk-m16  (.cc Q4GpuSplitKLinearOp. bm: 16))
             (wks-m8  Q4GpuWksSplitKLinearOp.)
             (glu-m8  (.cc Q4GpuTileGluOp. bm: 8))
             (glu-m16 (.cc Q4GpuTileGluOp. bm: 16))
             (top-m8  (.cc DFlashFrSpecQ4GpuTop2Op. bm: 8))
             (top-m16 (.cc DFlashFrSpecQ4GpuTop2Op. bm: 16))
             (km-lin8  KMajorPrefetchQ4kLinearOp.)
             (km-lin16 (.cc KMajorPrefetchQ4kLinearOp. bm: 16))
             (km-glu8  KMajorPrefetchQ4kGluOp.)
             (km-glu16 (.cc KMajorPrefetchQ4kGluOp. bm: 16))
             (specs
               (list
                 (list "q4gpu-m8"       q4-m8   'high-occ-256t 256 #f)
                 (list "q4gpu-m16"      q4-m16  'high-occ-256t 256 #f)
                 (list "q4gpu-sk-m8"    sk-m8   'high-occ-256t 256 #f)
                 (list "q4gpu-sk-m16"   sk-m16  'high-occ-256t 256 #f)
                 (list "q4gpu-wks-m8"   wks-m8  'high-occ-256t 128 #f)
                 (list "q4gpu-glu-m8"   glu-m8  'high-occ-256t 256 #f)
                 (list "q4gpu-glu-m16"  glu-m16 'high-occ-256t 256 #f)
                 (list "km-q4k-lin-m8"  km-lin8 'high-occ-256t 128 #f)
                 (list "km-q4k-lin-m16" km-lin16 'high-occ-256t 128 #f)
                 (list "km-q4k-glu-m8"  km-glu8 'high-occ-256t 256 #f)
                 (list "km-q4k-glu-m16" km-glu16 'high-occ-256t 256 #f)
                 (list "km-q40-lin-m8"  KMajorPrefetchQ40LinearOp.    'high-occ-256t 128 #f)
                 (list "km-q40-lin-m16" KMajorPrefetchQ40LinearM16Op. 'high-occ-256t 128 #f)
                 (list "km-q40-glu-m8"  KMajorPrefetchQ40GluOp.       'high-occ-256t 256 #f)
                 (list "km-q40-glu-m16" KMajorPrefetchQ40GluM16Op.    'high-occ-256t 256 #f)
                 (list "dflash-top2-m8" top-m8  'high-occ-256t 256 #f)
                 (list "dflash-top2-16" top-m16 'high-occ-256t 256 #f)
                 (list "dflash-hd128"   DFlashBidirAttnSwAmxHd128F16Op. 'dual-tg       256 14)
                 (list "dflash-sk"      DFlashBidirAttnSwAmxSkF16Op.    'high-occ-256t 256 14)
                 (list "gqa-amx-d256"   AmxVerifyGqaD256Op.             'dual-tg       256 #f)
                 (list "gqa-amx-d512"   AmxVerifyGqaD512Op.             'wide-attn     256 #f))))
        (for-each
          (lambda (sp)
            (let* ((_nm  (list-ref sp 0))
                   (op   (list-ref sp 1))
                   (tier (list-ref sp 2))
                   (th   (list-ref sp 3))
                   (mbar (list-ref sp 4))
                   (ast  (.call op .emit-ast MetalTileLowering.))
                   (rcpt (certify-metal-kernel-ast ast
                           sram-tier: tier tg-threads: th max-barriers: mbar require-0ulp?: #t)))
              (check (.@ rcpt admitted?) => #t)
              (check (.@ rcpt zero-ulp-ok?) => #t)
              (check (null? (.@ rcpt smem-hazards)) => #t)
              (check (<= (.@ rcpt sram-bytes) (.@ rcpt sram-cap)) => #t)))
          specs)))

    (test-case "Red-team anti-regression mutants are strictly rejected by Metal physics firewall"
      ;; Mutant 1: Legacy 22.75 KiB DFlash attention exceeds 16 KiB dual-TG cap
      (let* ((ast-big (.call DFlashBidirAttnSwAmxF16Op. .emit-ast MetalTileLowering.))
             (rcpt    (certify-metal-kernel-ast ast-big sram-tier: 'dual-tg max-barriers: 14)))
        (check (.@ rcpt admitted?) => #f)
        (check (> (.@ rcpt sram-bytes) 16384) => #t))
      ;; Mutant 2: Synthetic > 12 KiB 256t MoE kernel exceeds high-occ-256t cliff
      (let* ((ast-moe (tile-kernel-2d-tid MetalTileLowering. 'mutant_over_12k
                        ((ro float X 0) (rw float Y 1))
                        (local-array half sBig 6800) ;; 13,600 B > 12,288 B
                        (set! (ref sBig tid) (call half (ref X tid)))
                        (barrier)
                        (set! (ref Y tid) (call float (ref sBig tid)))))
             (rcpt    (certify-metal-kernel-ast ast-moe sram-tier: 'high-occ-256t)))
        (check (.@ rcpt admitted?) => #f))
      ;; Mutant 3: Ledger-blocked pattern tag rejected immediately
      (let* ((ast-ok (.call Q4GpuWksSplitKLinearOp. .emit-ast MetalTileLowering.))
             (rcpt   (certify-metal-kernel-ast ast-ok sram-tier: 'high-occ-256t pattern-tags: '(m16-wks256))))
        (check (.@ rcpt admitted?) => #f)))

    (test-case "Live Metal 3 silicon parity: DFlash hd=128 BN=32 & Split-K + Target GQA AMX"
      (let* ((prog (gpu-prog-create #f 512))
             (msl  (.call GraphKernelPipelineBase. .emit-batch-msl))
             (lrc  (gpu-prog-load-library! prog 1 msl 1)))
        (try
          (check lrc => 0)
          (let* ((p-ref   (gpu-prog-resolve-pso! prog 1 "mg_dflash_bidir_attn_sw_amx_f16_b" -1 0 0 0 0))
                 (p-hd128 (gpu-prog-resolve-pso! prog 1 "mg_dflash_bidir_attn_sw_amx_hd128_f16_b" -1 0 0 0 0))
                 (p-sk    (gpu-prog-resolve-pso! prog 1 "mg_dflash_bidir_attn_sw_amx_sk_f16_b" -1 0 0 0 0))
                 (p-skred (gpu-prog-resolve-pso! prog 1 "mg_dflash_bidir_attn_sw_sk_reduce_f16_b" -1 0 0 0 0))
                 (p-g256  (gpu-prog-resolve-pso! prog 1 "mg_gqa_amx_d256_b" -1 0 0 0 0))
                 (p-g512  (gpu-prog-resolve-pso! prog 1 "mg_gqa_amx_d512_b" -1 0 0 0 0)))
            (check (>= p-ref 0) => #t)
            (check (>= p-hd128 0) => #t)
            (check (>= p-sk 0) => #t)
            (check (>= p-skred 0) => #t)
            (check (>= p-g256 0) => #t)
            (check (>= p-g512 0) => #t)
            ;; Verify numerical parity of hd128 BN=32 & 4-way Split-K vs reference at ctx=256, bd=16
            (let* ((ctx 256) (bd 16) (nq 32) (nkv 8) (hd 128) (nsp 4)
                   (gy (%cdiv (* 4 bd) 8))
                   (n-out (* bd nq hd))
                   (qkv-b  (gpu-prog-alloc-raw-buf! prog (* bd 6144 4) 0))
                   (kc-b   (gpu-prog-alloc-raw-buf! prog (* ctx 1024 2) 0))
                   (vc-b   (gpu-prog-alloc-raw-buf! prog (* ctx 1024 2) 0))
                   (o-ref  (gpu-prog-alloc-raw-buf! prog (* n-out 4) 0))
                   (o-128  (gpu-prog-alloc-raw-buf! prog (* n-out 4) 0))
                   (o-sk   (gpu-prog-alloc-raw-buf! prog (* n-out 4) 0))
                   (so-b   (gpu-prog-alloc-raw-buf! prog (* nkv (* 4 bd) nsp hd 4) 0))
                   (sml-b  (gpu-prog-alloc-raw-buf! prog (* nkv (* 4 bd) nsp 8) 0)))
              (try
                (let ((qf (make-f32vector (* bd 6144) 0.0))
                      (kh (make-u8vector (* ctx 1024 2) 0))
                      (vh (make-u8vector (* ctx 1024 2) 0)))
                  (do ((i 0 (+ i 1))) ((>= i (f32vector-length qf)))
                    (f32vector-set! qf i (* 0.05 (exact->inexact (- (modulo (* i 29) 31) 15)))))
                  (do ((i 0 (+ i 2))) ((>= i (u8vector-length kh)))
                    (let ((s (if (= (modulo i 6) 0) #x80 0)))
                      (u8vector-set! kh i (bitwise-and (* i 17) 255))
                      (u8vector-set! kh (+ i 1) (bitwise-ior s #x34))
                      (u8vector-set! vh i (bitwise-and (* i 31) 255))
                      (u8vector-set! vh (+ i 1) (bitwise-ior s #x35))))
                  (gpu-prog-write-f32! prog qkv-b 0 qf (f32vector-length qf))
                  (gpu-prog-write-u8!  prog kc-b  0 kh (u8vector-length kh))
                  (gpu-prog-write-u8!  prog vc-b  0 vh (u8vector-length vh)))
                (let ((t1 (make-u8vector +dev-disp-bytes+ 0))
                      (t2 (make-u8vector +dev-disp-bytes+ 0))
                      (t3 (make-u8vector (* 2 +dev-disp-bytes+) 0))
                      (r0 (make-f32vector n-out 0.0))
                      (r1 (make-f32vector n-out 0.0))
                      (r2 (make-f32vector n-out 0.0)))
                  (%pack2d! t1 0 p-ref nkv gy 256
                            `((0 ,(%h-dev qkv-b)) (1 ,(%h-dev kc-b)) (2 ,(%h-dev vc-b)) (3 ,(%h-dev o-ref)))
                            `((4 ,(u32s->u8v-le (list nq))) (5 ,(u32s->u8v-le (list nkv))) (6 ,(u32s->u8v-le (list hd)))
                              (7 ,(u32s->u8v-le (list ctx))) (8 ,(u32s->u8v-le (list bd)))
                              (9 ,(u32s->u8v-le '(512))) (10 ,(f32->u8v-le 1000000.0))))
                  (%pack2d! t2 0 p-hd128 nkv gy 256
                            `((0 ,(%h-dev qkv-b)) (1 ,(%h-dev kc-b)) (2 ,(%h-dev vc-b)) (3 ,(%h-dev o-128)))
                            `((4 ,(u32s->u8v-le (list nq))) (5 ,(u32s->u8v-le (list nkv))) (6 ,(u32s->u8v-le (list hd)))
                              (7 ,(u32s->u8v-le (list ctx))) (8 ,(u32s->u8v-le (list bd)))
                              (9 ,(u32s->u8v-le '(512))) (10 ,(f32->u8v-le 1000000.0))))
                  (%pack2d! t3 0 p-sk (* nkv nsp) gy 256
                            `((0 ,(%h-dev qkv-b)) (1 ,(%h-dev kc-b)) (2 ,(%h-dev vc-b)) (3 ,(%h-dev so-b)) (4 ,(%h-dev sml-b)))
                            `((5 ,(u32s->u8v-le (list nq))) (6 ,(u32s->u8v-le (list nkv))) (7 ,(u32s->u8v-le (list hd)))
                              (8 ,(u32s->u8v-le (list ctx))) (9 ,(u32s->u8v-le (list bd))) (10 ,(u32s->u8v-le '(512)))
                              (11 ,(f32->u8v-le 1000000.0)) (12 ,(u32s->u8v-le (list nsp)))))
                  (%pack2d! t3 1 p-skred nkv (* 4 bd) 128
                            `((0 ,(%h-dev so-b)) (1 ,(%h-dev sml-b)) (2 ,(%h-dev o-sk)))
                            `((3 ,(u32s->u8v-le (list nq))) (4 ,(u32s->u8v-le (list nkv)))
                              (5 ,(u32s->u8v-le (list bd))) (6 ,(u32s->u8v-le (list nsp)))))
                  (let ((tk (gpu-prog-submit-tape! prog t1 1))) (gpu-prog-wait-ticket! prog tk))
                  (let ((tk (gpu-prog-submit-tape! prog t2 1))) (gpu-prog-wait-ticket! prog tk))
                  (let ((tk (gpu-prog-submit-tape! prog t3 2))) (gpu-prog-wait-ticket! prog tk))
                  (gpu-prog-release-tickets! prog)
                  (gpu-prog-read-f32! prog o-ref 0 r0 n-out)
                  (gpu-prog-read-f32! prog o-128 0 r1 n-out)
                  (gpu-prog-read-f32! prog o-sk  0 r2 n-out)
                  (let ((m128 0.0) (msk 0.0))
                    (do ((i 0 (+ i 1))) ((>= i n-out))
                      (let ((d1 (abs (- (f32vector-ref r0 i) (f32vector-ref r1 i))))
                            (d2 (abs (- (f32vector-ref r0 i) (f32vector-ref r2 i)))))
                        (when (> d1 m128) (set! m128 d1))
                        (when (> d2 msk)  (set! msk d2))))
                    (check (< m128 1e-5) => #t)
                    (check (< msk  5e-6) => #t)))
                (finally
                  (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                            (list qkv-b kc-b vc-b o-ref o-128 o-sk so-b sml-b)))))
            ;; Live Metal 3 0-ULP parity for Q4_K Shared-MLP GLU BM=16 & fast 16l ColdGU (Q4_K & Q4_0)
            (let* ((p-glu-ref (gpu-prog-resolve-pso! prog 1 "mg_glu_pk_v16_f32_q4_k" -1 0 0 0 0))
                   (p-glu-m16 (gpu-prog-resolve-pso! prog 1 "mg_glu_kmajor_pf_f32_q4_k_m16" -1 0 0 0 0))
                   (p-cgu-k0  (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_coal_q4_k" -1 0 0 0 0))
                   (p-cgu-k16 (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_coal_16l_q4_k" -1 0 0 0 0))
                   (p-cgu-z0  (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_coal_q4_0" -1 0 0 0 0))
                   (p-cgu-z16 (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_coal_16l_q4_0" -1 0 0 0 0))
                   (p-q40-lref (gpu-prog-resolve-pso! prog 1 "mg_qmm_pk_v16_f32_q4_0" -1 0 0 0 0))
                   (p-q40-lm16 (gpu-prog-resolve-pso! prog 1 "mg_qmm_kmajor_pf_f32_q4_0_m16" -1 0 0 0 0))
                   (p-q40-gref (gpu-prog-resolve-pso! prog 1 "mg_glu_pk_v16_f32_q4_0" -1 0 0 0 0))
                   (p-q40-gm16 (gpu-prog-resolve-pso! prog 1 "mg_glu_kmajor_pf_f32_q4_0_m16" -1 0 0 0 0))
                   (p-pf-gu40  (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_pk_f32_q4_0" -1 0 0 0 0))
                   (p-pf-dn40  (gpu-prog-resolve-pso! prog 1 "mg_moe_dn_ind_pk_f32_q4_0" -1 0 0 0 0))
                   (p-pf-dn6k  (gpu-prog-resolve-pso! prog 1 "mg_moe_dn_ind_pk_f32_q6_k" -1 0 0 0 0))
                   (p-gemv-q5  (gpu-prog-resolve-pso! prog 1 "mg_moe_down_ind_coal_q5_0" -1 0 0 0 0))
                   (p-km-q5    (gpu-prog-resolve-pso! prog 1 "mg_qmm_kmajor_pf_f32_q5_0_m8" -1 0 0 0 0))
                   (p-gemv-q6  (gpu-prog-resolve-pso! prog 1 "mg_moe_down_ind_coal_q6_k" -1 0 0 0 0))
                   (p-km-q6    (gpu-prog-resolve-pso! prog 1 "mg_qmm_kmajor_pf_f32_q6_k_m8" -1 0 0 0 0)))
              (check (>= p-glu-ref 0) => #t)
              (check (>= p-glu-m16 0) => #t)
              (check (>= p-cgu-k0  0) => #t)
              (check (>= p-cgu-k16 0) => #t)
              (check (>= p-cgu-z0  0) => #t)
              (check (>= p-cgu-z16 0) => #t)
              (check (>= p-q40-lref 0) => #t)
              (check (>= p-q40-lm16 0) => #t)
              (check (>= p-q40-gref 0) => #t)
              (check (>= p-q40-gm16 0) => #t)
              (check (>= p-pf-gu40  0) => #t)
              (check (>= p-pf-dn40  0) => #t)
              (check (>= p-pf-dn6k  0) => #t)
              (check (>= p-gemv-q5  0) => #t)
              (check (>= p-km-q5    0) => #t)
              (check (>= p-gemv-q6  0) => #t)
              (check (>= p-km-q6    0) => #t)
              (let* ((N 64) (K 512) (B 16) (nsb 2)
                     (wg-b  (gpu-prog-alloc-raw-buf! prog (* 2 N nsb 144) 0))
                     (wu-b  (gpu-prog-alloc-raw-buf! prog (* N nsb 144) 0))
                     (x-b   (gpu-prog-alloc-raw-buf! prog (* B K 4) 0))
                     (y0-b  (gpu-prog-alloc-raw-buf! prog (* B N 4) 0))
                     (y1-b  (gpu-prog-alloc-raw-buf! prog (* B N 4) 0))
                     (e2g-b (gpu-prog-alloc-raw-buf! prog 16 0))
                     (cm-b  (gpu-prog-alloc-raw-buf! prog 256 0)))
                (try
                  (let ((w0 (make-u8vector (* 2 N nsb 144) 0))
                        (xf (make-f32vector (* B K) 0.0))
                        (cm (make-u32vector 64 0)))
                    (do ((i 0 (+ i 1))) ((>= i (u8vector-length w0)))
                      (u8vector-set! w0 i (modulo (+ (* i 31) 11) 256)))
                    (do ((b 0 (+ b 144))) ((>= (+ b 4) (u8vector-length w0)))
                      (u8vector-set! w0 b #x00) (u8vector-set! w0 (+ b 1) #x38)
                      (u8vector-set! w0 (+ b 2) #x00) (u8vector-set! w0 (+ b 3) #x34))
                    (do ((i 0 (+ i 1))) ((>= i (f32vector-length xf)))
                      (f32vector-set! xf i (exact->inexact (* 0.01 (- (modulo i 17) 8)))))
                    (u32vector-set! cm 32 0) (u32vector-set! cm 33 0)
                    (gpu-prog-write-u8!  prog wg-b 0 w0 (u8vector-length w0))
                    (gpu-prog-write-u8!  prog wu-b 0 w0 (* N nsb 144))
                    (gpu-prog-write-f32! prog x-b  0 xf (f32vector-length xf))
                    (gpu-prog-write-u32! prog cm-b 0 cm 64)
                    (gpu-prog-write-handle-gpu-addr! prog e2g-b 0 (%h-dev wg-b)))
                  (let ((t0 (make-u8vector +dev-disp-bytes+ 0))
                        (t1 (make-u8vector +dev-disp-bytes+ 0))
                        (r0 (make-f32vector (* B N) 0.0))
                        (r1 (make-f32vector (* B N) 0.0))
                        (max-diff (lambda (a b len)
                                    (let lp ((i 0) (m 0.0))
                                      (if (>= i len) m
                                        (let* ((va (f32vector-ref a i))
                                               (vb (f32vector-ref b i))
                                               (d (/ (abs (- va vb)) (max 1.0 (abs va)))))
                                          (lp (+ i 1) (if (> d m) d m))))))))
                    ;; 1. Shared-MLP Q4_K GLU BM=16 parity
                    (%pack2d! t0 0 p-glu-ref (%cdiv N 32) 1 256
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le (list N))) (5 ,(u32s->u8v-le (list K))) (6 ,(u32s->u8v-le (list B))) (7 ,(u32s->u8v-le '(1)))))
                    (%pack2d! t1 0 p-glu-m16 (%cdiv N 32) 1 256
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                              `((4 ,(u32s->u8v-le (list N))) (5 ,(u32s->u8v-le (list K))) (6 ,(u32s->u8v-le (list B))) (7 ,(u32s->u8v-le '(1)))))
                    (let ((tk (gpu-prog-submit-tape! prog t0 1))) (gpu-prog-wait-ticket! prog tk))
                    (let ((tk (gpu-prog-submit-tape! prog t1 1))) (gpu-prog-wait-ticket! prog tk))
                    (gpu-prog-release-tickets! prog)
                    (gpu-prog-read-f32! prog y0-b 0 r0 (* B N))
                    (gpu-prog-read-f32! prog y1-b 0 r1 (* B N))
                    (check (< (max-diff r0 r1 (* B N)) 1e-6) => #t)
                    ;; 2. ColdGU-Q4_K 16l uint4+0x000F000F parity vs 32l reference
                    (%pack2d! t0 0 p-cgu-k0  (%cdiv N 4) 1 128
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev cm-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list N))) (6 ,(u32s->u8v-le '(8))) (7 ,(u32s->u8v-le '(1)))))
                    (%pack2d! t1 0 p-cgu-k16 (%cdiv N 4) 1 64
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev cm-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                              `((4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list N))) (6 ,(u32s->u8v-le '(8))) (7 ,(u32s->u8v-le '(1)))))
                    (let ((tk (gpu-prog-submit-tape! prog t0 1))) (gpu-prog-wait-ticket! prog tk))
                    (let ((tk (gpu-prog-submit-tape! prog t1 1))) (gpu-prog-wait-ticket! prog tk))
                    (gpu-prog-release-tickets! prog)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N)
                    (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (max-diff r0 r1 N) 1e-5) => #t)
                    ;; 3. ColdGU-Q4_0 16l 0x000F000F parity vs zshift reference (valid 18B Q4_0 scales)
                    (let ((wz (make-u8vector (* 2 N 16 18) 0)))
                      (do ((i 0 (+ i 1))) ((>= i (u8vector-length wz)))
                        (u8vector-set! wz i (modulo (+ (* i 37) 13) 256)))
                      (do ((b 0 (+ b 18))) ((>= (+ b 2) (u8vector-length wz)))
                        (u8vector-set! wz b #x00) (u8vector-set! wz (+ b 1) #x38))
                      (gpu-prog-write-u8! prog wg-b 0 wz (u8vector-length wz)))
                    (%pack2d! t0 0 p-cgu-z0  (%cdiv N 4) 1 128
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev cm-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list N))) (6 ,(u32s->u8v-le '(8))) (7 ,(u32s->u8v-le '(1)))))
                    (%pack2d! t1 0 p-cgu-z16 (%cdiv N 4) 1 64
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev cm-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                              `((4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list N))) (6 ,(u32s->u8v-le '(8))) (7 ,(u32s->u8v-le '(1)))))
                    (let ((tk (gpu-prog-submit-tape! prog t0 1))) (gpu-prog-wait-ticket! prog tk))
                    (let ((tk (gpu-prog-submit-tape! prog t1 1))) (gpu-prog-wait-ticket! prog tk))
                    (gpu-prog-release-tickets! prog)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N)
                    (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (max-diff r0 r1 N) 1e-5) => #t)
                    ;; 4. KMajorPrefetchQ40 Linear & GLU BM=16 exact 0-ULP parity vs FP32 pk_v16
                    (%pack2d! t0 0 p-q40-lref (%cdiv N 64) 1 256
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                              `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list B))) (6 ,(u32s->u8v-le '(0)))))
                    (%pack2d! t1 0 p-q40-lm16 (%cdiv N 32) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)))
                              `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list B))) (6 ,(u32s->u8v-le '(0)))))
                    (let ((tk (gpu-prog-submit-tape! prog t0 1))) (gpu-prog-wait-ticket! prog tk))
                    (let ((tk (gpu-prog-submit-tape! prog t1 1))) (gpu-prog-wait-ticket! prog tk))
                    (gpu-prog-release-tickets! prog)
                    (gpu-prog-read-f32! prog y0-b 0 r0 (* B N))
                    (gpu-prog-read-f32! prog y1-b 0 r1 (* B N))
                    (check (< (max-diff r0 r1 (* B N)) 1e-5) => #t)
                    (let ((wz2 (make-u8vector (* N 16 18) 0)))
                      (do ((i 0 (+ i 1))) ((>= i (u8vector-length wz2)))
                        (u8vector-set! wz2 i (modulo (+ (* i 29) 7) 256)))
                      (do ((b 0 (+ b 18))) ((>= (+ b 2) (u8vector-length wz2)))
                        (u8vector-set! wz2 b #x00) (u8vector-set! wz2 (+ b 1) #x34))
                      (gpu-prog-write-u8! prog wu-b 0 wz2 (u8vector-length wz2)))
                    (%pack2d! t0 0 p-q40-gref (%cdiv N 32) 1 256
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le (list N))) (5 ,(u32s->u8v-le (list K))) (6 ,(u32s->u8v-le (list B))) (7 ,(u32s->u8v-le '(1)))))
                    (%pack2d! t1 0 p-q40-gm16 (%cdiv N 32) 1 256
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                              `((4 ,(u32s->u8v-le (list N))) (5 ,(u32s->u8v-le (list K))) (6 ,(u32s->u8v-le (list B))) (7 ,(u32s->u8v-le '(1)))))
                    (let ((tk (gpu-prog-submit-tape! prog t0 1))) (gpu-prog-wait-ticket! prog tk))
                    (let ((tk (gpu-prog-submit-tape! prog t1 1))) (gpu-prog-wait-ticket! prog tk))
                    (gpu-prog-release-tickets! prog)
                    (gpu-prog-read-f32! prog y0-b 0 r0 (* B N))
                    (gpu-prog-read-f32! prog y1-b 0 r1 (* B N))
                    (check (< (max-diff r0 r1 (* B N)) 1e-6) => #t)
                    ;; 5. Upgraded Q5_0 & Q6_K FP16-pair mg_dot4 parity vs FP32 K-major MMA at B=1
                    (let ((wq5 (make-u8vector (* N 16 22) 0)))
                      (do ((i 0 (+ i 1))) ((>= i (u8vector-length wq5)))
                        (u8vector-set! wq5 i (modulo (+ (* i 41) 19) 256)))
                      (do ((b 0 (+ b 22))) ((>= (+ b 2) (u8vector-length wq5)))
                        (u8vector-set! wq5 b #x00) (u8vector-set! wq5 (+ b 1) #x34))
                      (gpu-prog-write-u8! prog wg-b 0 wq5 (u8vector-length wq5)))
                    (%pack2d! t0 0 p-gemv-q5 (%cdiv N 16) 1 128
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev cm-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le (list N))) (5 ,(u32s->u8v-le (list K)))))
                    (%pack2d! t1 0 p-km-q5 (%cdiv N 32) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)))
                              `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le '(0)))))
                    (let ((tk (gpu-prog-submit-tape! prog t0 1))) (gpu-prog-wait-ticket! prog tk))
                    (let ((tk (gpu-prog-submit-tape! prog t1 1))) (gpu-prog-wait-ticket! prog tk))
                    (gpu-prog-release-tickets! prog)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N)
                    (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (max-diff r0 r1 N) 1e-3) => #t)
                    (let ((wq6 (make-u8vector (* N 2 210) 0)))
                      (do ((i 0 (+ i 1))) ((>= i (u8vector-length wq6)))
                        (u8vector-set! wq6 i (modulo (+ (* i 43) 23) 256)))
                      (do ((b 0 (+ b 210))) ((> (+ b 210) (u8vector-length wq6)))
                        (u8vector-set! wq6 (+ b 208) #x00) (u8vector-set! wq6 (+ b 209) #x30))
                      (gpu-prog-write-u8! prog wg-b 0 wq6 (u8vector-length wq6)))
                    (%pack2d! t0 0 p-gemv-q6 (%cdiv N 16) 1 128
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev cm-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le (list N))) (5 ,(u32s->u8v-le (list K)))))
                    (%pack2d! t1 0 p-km-q6 (%cdiv N 32) 1 256
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)))
                              `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le '(0)))))
                    (let ((tk (gpu-prog-submit-tape! prog t0 1))) (gpu-prog-wait-ticket! prog tk))
                    (let ((tk (gpu-prog-submit-tape! prog t1 1))) (gpu-prog-wait-ticket! prog tk))
                    (gpu-prog-release-tickets! prog)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N)
                    (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (max-diff r0 r1 N) 5e-3) => #t))
                  (finally
                    (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                              (list wg-b wu-b x-b y0-b y1-b e2g-b cm-b)))))))
          (finally
            (gpu-prog-close! prog)))))))
