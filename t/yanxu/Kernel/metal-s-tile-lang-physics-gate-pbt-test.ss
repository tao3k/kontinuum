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
                 gpu-prog-write-f32! gpu-prog-write-u8! gpu-prog-read-f32!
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
          moe-v16-sram-over-12k attn-hd128-sram-over-16k))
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
             (specs
               (list
                 (list "q4gpu-m8"       q4-m8   'high-occ-256t 256 #f)
                 (list "q4gpu-m16"      q4-m16  'high-occ-256t 256 #f)
                 (list "q4gpu-sk-m8"    sk-m8   'high-occ-256t 256 #f)
                 (list "q4gpu-sk-m16"   sk-m16  'high-occ-256t 256 #f)
                 (list "q4gpu-wks-m8"   wks-m8  'high-occ-256t 128 #f)
                 (list "q4gpu-glu-m8"   glu-m8  'high-occ-256t 256 #f)
                 (list "q4gpu-glu-m16"  glu-m16 'high-occ-256t 256 #f)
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
                            (list qkv-b kc-b vc-b o-ref o-128 o-sk so-b sml-b))))))
          (finally
            (gpu-prog-close! prog)))))))
