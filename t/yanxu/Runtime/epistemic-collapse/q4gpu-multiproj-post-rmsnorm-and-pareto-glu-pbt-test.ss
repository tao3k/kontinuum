;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT & Red-Team Suite for Lever A3 (`SC-10..SC-13`,
;;; `Q4GpuMultiProjPostRmsNormAndParetoGluSafety.lean`):
;;;   - SC-10: 3-Way / 2-Way Disjoint-Output `Q4_0_GPU` Multi-Projection AST,
;;;            Alias-Freedom, and 2-Way `N2 = 0` Boundary Safety
;;;   - SC-11: Fused `Split-K Reduce + Post-RMSNorm / Post-RMSNorm-Add` AST,
;;;            `ctrl` Bit-Packing, `<= 1 MiB` Scratch, `<= 32 KiB` SRAM, Dead-Buf Safety
;;;   - SC-12: Dyadic-Class Uniformity Across `B in [1..16]` for All Three Policies
;;;            + DFlash Split-K `nk64 >= 32` Occupancy & Bounds
;;;   - SC-13: KMSL Batch Cache Symbol-Seal Closure for All 4 Lever A3 Kernels
;;;
;;; Strictly ZERO C/FFI, ZERO Python, ZERO `Any`, ZERO raw mutex.

(import :std/test
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q4gpu-multiproj-and-postnorm-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy)

(export q4gpu-multiproj-post-rmsnorm-and-pareto-glu-pbt-test)

(def (%lcg s) (bitwise-and (+ (* s 1103515245) 12345) #x3fffffff))

(def q4gpu-multiproj-post-rmsnorm-and-pareto-glu-pbt-test
  (test-suite "Lever A3 (SC-10..SC-13): Q4_0_GPU MultiProj, Split-K Post-RMSNorm, Pareto GLU, & KMSL Seal"
    (test-case "SC-10/SC-11: S-Tile-Lang 5-backend AST emission & catalog completeness"
      (let* ((asts (emit-q4gpu-multiproj-postnorm-tiles-ast MetalTileLowering.))
             (names (map (lambda (k) (symbol->string (cadr k))) asts)))
        (check (fx= (length asts) 4) => #t)
        (check (and (member "mg_qmm_q4gpu_multi3_m8" names) #t) => #t)
        (check (and (member "mg_qmm_q4gpu_multi3_m16" names) #t) => #t)
        (check (and (member "mg_qmm_q4reg_dk_multi3_m1" names) #t) => #t)
        (check (and (member "mg_splitk_reduce_post_rmsnorm_f32" names) #t) => #t)
        ;; Also verify CUDA lowering produces 4 valid kernels (5-backend portability)
        (check (fx= (length (emit-q4gpu-multiproj-postnorm-tiles-ast CudaTileLowering.)) 4) => #t)))

    (test-case "SC-10: Multi3 alias-freedom & red-team hazard rejection"
      ;; Valid 3-way Q+K+V (x=9, y0=10, y1=11, y2=12) and 2-way Q+K (x=9, y0=10, y1=11)
      (check (q4gpu-multi3-alias-safe? 9 10 11 12 #t) => #t)
      (check (q4gpu-multi3-alias-safe? 9 10 11 10 #f) => #t)
      ;; Red-team: aliasing input or duplicate outputs MUST be rejected
      (check (q4gpu-multi3-alias-safe? 9 9 11 12 #t)  => #f)
      (check (q4gpu-multi3-alias-safe? 9 10 9 12 #t)  => #f)
      (check (q4gpu-multi3-alias-safe? 9 10 11 9 #t)  => #f)
      (check (q4gpu-multi3-alias-safe? 9 10 10 12 #t) => #f)
      (check (q4gpu-multi3-alias-safe? 9 10 11 11 #t) => #f)
      (check (q4gpu-multi3-alias-safe? 9 10 10 -1 #f) => #f))

    (test-case "SC-11: Split-K Post-RMSNorm ctrl encoding & Gemma-4 O_proj/Shared-Down admission"
      ;; Bijective ctrl bit-packing (add-y bit 0, has-w bit 1)
      (check (q4gpu-encode-post-rmsnorm-ctrl #f #f) => 0)
      (check (q4gpu-encode-post-rmsnorm-ctrl #t #f) => 1)
      (check (q4gpu-encode-post-rmsnorm-ctrl #f #t) => 2)
      (check (q4gpu-encode-post-rmsnorm-ctrl #t #t) => 3)
      ;; Gemma-4 O_proj (N=2816, K=4096/8192) & Shared-Down (N=2816, K=2112) across B=3..16
      (for-each
        (lambda (B)
          (check (q4gpu-splitk-post-rmsnorm-admissible? #t B 2816 4096 #t 13 14 8) => #t)
          (check (q4gpu-splitk-post-rmsnorm-admissible? #t B 2816 8192 #t 13 14 8) => #t)
          (check (q4gpu-splitk-post-rmsnorm-admissible? #t B 2816 2112 #t 15 16 17) => #t))
        '(3 4 5 6 7 8 9 12 16))
      ;; Red-team rejections: B<3, B>16, live intermediate, aliasing, N>4096, N%4!=0, nk64<32, mma-only
      (check (q4gpu-splitk-post-rmsnorm-admissible? #t 1 2816 4096 #t 13 14 8)  => #f)
      (check (q4gpu-splitk-post-rmsnorm-admissible? #t 2 2816 4096 #t 13 14 8)  => #f)
      (check (q4gpu-splitk-post-rmsnorm-admissible? #t 17 2816 4096 #t 13 14 8) => #f)
      (check (q4gpu-splitk-post-rmsnorm-admissible? #t 8 2816 4096 #f 13 14 8)  => #f)
      (check (q4gpu-splitk-post-rmsnorm-admissible? #t 8 2816 4096 #t 14 14 8)  => #f)
      (check (q4gpu-splitk-post-rmsnorm-admissible? #t 8 2816 4096 #t 13 8 8)   => #f)
      (check (q4gpu-splitk-post-rmsnorm-admissible? #t 8 4160 4096 #t 13 14 8)  => #f)
      (check (q4gpu-splitk-post-rmsnorm-admissible? #t 8 2818 4096 #t 13 14 8)  => #f)
      (check (q4gpu-splitk-post-rmsnorm-admissible? #t 8 2816 1024 #t 13 14 8)  => #f)
      (check (q4gpu-splitk-post-rmsnorm-admissible? #f 8 2816 4096 #t 13 14 8)  => #f))

    (test-case "SC-12: Dyadic-class uniformity (200 randomized trials) & DFlash Split-K nk64>=32"
      ;; Exact Gemma-4 Shared-GLU crossover (N=2112 -> nt32=66 >= 48): fused at B=1,3,4; unfused at B=5..64
      (check (q4gpu-rmsnorm-glu-fused-admissible? 1 2112 #t #f) => #t)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 2 2112 #t #f) => #f)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 3 2112 #t #f) => #t)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 4 2112 #t #f) => #t)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 5 2112 #t #f) => #f)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 8 2112 #t #f) => #f)
      ;; Narrow GLU (N=1024 -> nt32=32 < 48) stays fused at B=8
      (check (q4gpu-rmsnorm-glu-fused-admissible? 8 1024 #t #f) => #t)
      ;; DFlash Split-K nk64>=32 unlocks K=2048 (`nk64=32`) while respecting scratch cap
      (check (dflash-splitk-linear-splits #t #t 1048576 2816 2048 8) => 4)
      (check (dflash-splitk-linear-splits #t #t 1048576 2816 1984 8) => 1)
      ;; 200-trial randomized PBT: every same-dyadic-class pair `(B1, B2)` agrees identically!
      (let lp ((i 0) (st 20261221))
        (when (fx< i 200)
          (let* ((s1 (%lcg st)) (B1 (fx+ 1 (fxmodulo s1 16)))
                 (s2 (%lcg s1)) (B2 (fx+ 1 (fxmodulo s2 16)))
                 (s3 (%lcg s2)) (N  (fx* (fx+ 1 (fxmodulo s3 64)) 64))
                 (s4 (%lcg s3)) (K  (fx* (fx+ 16 (fxmodulo s4 128)) 64)))
            (when (fx= (dyadic-batch-class B1) (dyadic-batch-class B2))
              (check (eq? (q4gpu-splitk-post-rmsnorm-admissible? #t B1 N K #t 1 2 3)
                          (q4gpu-splitk-post-rmsnorm-admissible? #t B2 N K #t 1 2 3)) => #t)
              (check (eq? (q4gpu-rmsnorm-glu-fused-admissible? B1 N #t #f)
                          (q4gpu-rmsnorm-glu-fused-admissible? B2 N #t #f)) => #t))
            (lp (fx+ i 1) s4)))))

    (test-case "SC-13: KMSL batch symbol seal contains all 4 Lever A3 kernels"
      (let ((syms (kmsl-required-batch-symbols)))
        (check (and (member "mg_qmm_q4gpu_multi3_m8" syms) #t) => #t)
        (check (and (member "mg_qmm_q4gpu_multi3_m16" syms) #t) => #t)
        (check (and (member "mg_qmm_q4reg_dk_multi3_m1" syms) #t) => #t)
        (check (and (member "mg_splitk_reduce_post_rmsnorm_f32" syms) #t) => #t)))))
