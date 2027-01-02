;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for Pillar B: Clean-File Read-Only In-RAM Strided Recovery,
;;; Zero-Staging-Bloat Clamping, and B=1 Dense Kernel Fusion & Warp-SIMD Argmax
;;; (`t/yanxu/Runtime/wavefront/physical-roofline-and-inram-clean-mmap-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/std/decoding/features/dflash/tree-builder
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q6k-linear-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-moe-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-moe-v16-tiles
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-cost-model
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-gdn-decode-tiles
        :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/dflash-block-diffusion-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/split-k-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-pre
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/persistent-megakernel-vm-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/s-tile-lang/lowering
        :tao3k/kontinuum/kernel/s-tile-lang/dispatch-mop
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver-state-and-guards
        (only-in :clan/poo/object .@ .call))

(export physical-roofline-and-inram-clean-mmap-pbt-test)

(def (%lcg s) (bitwise-and (+ (* s 1103515245) 12345) #x3FFFFFFF))

(def physical-roofline-and-inram-clean-mmap-pbt-test
  (test-suite "Pillar B: Clean-Mmap In-RAM Strided Recovery & B=1 Kernel Fusion PBTs"

    (test-case "PB-1: Scale-invariant Clean-Mmap In-RAM admission & zero-staging-bloat clamp"
      ;; M2 Pro 32 GiB shared desktop (eav=12 GiB, denseKv=2024 MiB):
      ;; Gemma4-26B (16018 MiB) cleanly admitted to inram-strided (128/128, 1-CB)
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 32768 21845 12000 0 0) => #t)
      ;; Qwen4-35B (34000 MiB) on 32 GiB host: strictly rejected -> stays on Over-RAM EA-1..4
      (check (wavefront-inram-clean-mmap-admissible? 34000 0 450 2500 33 32768 21845 20000 0 0) => #f)
      ;; Gemma4-26B on 16 GiB host: strictly rejected -> Over-RAM EA-1..4
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 16384 10922 10000 0 0) => #f)
      ;; Qwen4-35B on 64 GiB host (eav=32 GiB): cleanly admitted
      (check (wavefront-inram-clean-mmap-admissible? 34000 0 450 2500 33 65536 49152 32000 0 0) => #t)
      ;; Red-team pressure / swapout / severe starvation fail-closed
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 32768 21845 15000 1 0) => #f)
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 32768 21845 15000 0 5) => #f)
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 32768 21845 3000  0 0) => #f)
      ;; Zero-staging-bloat clamp: inram-admitted clamps 185 -> sc-min (8), Over-RAM keeps 185
      (check (wavefront-inram-staging-cap-clamp #t 185 8) => 8)
      (check (wavefront-inram-staging-cap-clamp #f 185 8) => 185)
      (check (wavefront-inram-staging-cap-clamp #f 4   8) => 8)
      ;; 200-trial randomized monotonicity & fail-closed PBT
      (let lp ((i 0) (st 20261229))
        (when (fx< i 200)
          (let* ((s1 (%lcg st)) (tram (fx* (fx+ 8 (fxmodulo s1 120)) 1024))
                 (s2 (%lcg s1)) (comp (fx* (fx+ 1 (fxmodulo s2 60)) 1024))
                 (s3 (%lcg s2)) (eav  (fxmodulo s3 tram))
                 (s4 (%lcg s3)) (prs  (fxmodulo s4 3))
                 (s5 (%lcg s4)) (swp  (fxmodulo s5 3))
                 (adm (wavefront-inram-clean-mmap-admissible? comp 0 450 2048 33 tram 0 eav prs swp)))
            (when (or (fx> prs 0) (fx> swp 0))
              (check adm => #f))
            (when adm
              (check (fx<= (fx+ comp 450) (wavefront-adaptive-inram-ceiling-mib tram 0 1875 75)) => #t))
            (lp (fx+ i 1) s5)))))

    (test-case "PB-2: B=1 RMSNorm+GLU wide N admission & direct RMSNorm+QKV MSL AST emission"
      ;; OpenJEV-4B FFN N=9216, K=2560 admitted at B=1; N=2112 preserved; N>16384 rejected
      (check (q4gpu-rmsnorm-glu-fused-admissible? 1 9216 #t #f) => #t)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 1 2112 #t #f) => #t)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 1 20000 #t #f) => #f)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 1 9216 #f #f) => #f)
      ;; Verify kont_direct_rmsnorm_qkv_vm_q4gpu_m1 emits cleanly into slot-7 PVM MSL
      (let ((msl (emit-persistent-megakernel-vm-msl)))
        (check (and (string? msl) (fx> (string-length msl) 1000)) => #t)
        (check (not (not (string-contains msl "kont_direct_rmsnorm_qkv_vm_q4gpu_m1"))) => #t)
        (check (not (not (string-contains msl "as_type<float>(dims1.y)"))) => #t)))

    (test-case "PC-1..PC-4: Scale-invariant arena admission, decoupled B=16 draft, B=2 reg Hot-MoE & anti-regression"
      ;; PC-1: 32 GiB M2 Pro admits Gemma4-26B Q4_K dense spine (830 MiB) & OpenJEV-4B Q4_0 (2254 MiB)
      (check (wavefront-scale-invariant-arena-admissible? #t #t #f #t 0 32768 6000 830  4096 0 0 2048) => #t)
      (check (wavefront-scale-invariant-arena-admissible? #f #f #f #t 0 32768 6000 2254 4096 0 0 2048) => #t)
      ;; Over-RAM MoE (inram=#f) strictly rejected (0 B extra); pressure/swapout/active-turn fail closed
      (check (wavefront-scale-invariant-arena-admissible? #t #f #f #t 0 32768 12000 830  4096 0 0 2048) => #f)
      (check (wavefront-scale-invariant-arena-admissible? #t #t #f #t 0 32768 12000 830  4096 1 0 2048) => #f)
      (check (wavefront-scale-invariant-arena-admissible? #t #t #f #t 0 32768 12000 830  4096 0 3 2048) => #f)
      (check (wavefront-scale-invariant-arena-admissible? #f #f #f #t 1 32768 16000 2254 4096 0 0 2048) => #f)
      ;; 16 GiB edge host rejects > 10% total RAM (1800 > 1638) MoE dense spine
      (check (wavefront-scale-invariant-arena-admissible? #t #t #f #t 0 16384 10000 1800 4096 0 0 2048) => #f)
      ;; PC-2: Decoupled wide-block async drafting stays at 16 for In-RAM Strided, 8 for Over-RAM
      (check (dflash-decoupled-draft-block-size #t 16 8 16) => 16)
      (check (dflash-decoupled-draft-block-size #f 16 8 16) => 8)
      ;; PC-3: B=2 zero-barrier register-hoisted Hot-MoE admissible for Gemma4-26B (H=2816, ff_e=704)
      (check (wavefront-coal-hot-reg-gu-q4k-admissible? 2 2816 704) => #t)
      (check (wavefront-coal-hot-reg-dn-q8-admissible?  2 2816 704) => #t)
      (check (wavefront-inram-dflash-asymmetric-floor-rank #t #t #t 0 2) => 0)
      (check (wavefront-inram-dflash-asymmetric-floor-rank #t #t #t 2 2) => 2)
      ;; PC-4: Fail-closed In-RAM anti-regression audit rejects silent fallback to 3-7 tok/s slow path
      (check (wavefront-inram-anti-regression-ok? #t #t 128 128 30  30 0 0 0) => #t)
      (check (wavefront-inram-anti-regression-ok? #t #f 57  128 192 30 0 0 0) => #f)
      (check (wavefront-inram-anti-regression-ok? #t #t 128 128 192 30 0 0 0) => #f)
      (check (wavefront-inram-anti-regression-ok? #t #t 128 128 30  30 1 0 0) => #f)
      (check (wavefront-inram-anti-regression-ok? #t #t 128 128 30  30 0 1 0) => #f)
      (check (wavefront-inram-anti-regression-ok? #t #t 128 128 30  30 0 0 1) => #f)
      (check (wavefront-inram-anti-regression-ok? #f #f 57  128 192 30 5 5 5) => #t))

    (test-case "Bellman sunk-cost eblk closure, demand-driven B=8 horizon, & Q4_0 K-major MoE AST"
      ;; Bellman sunk-cost post-diffusion accepts net-positive draft even when c_obs = 0.72 > 0.60
      (let* ((ht (make-u32vector 16 0))
             (hm (make-f32vector 32 0.0))
             (ot (make-s32vector 16 0))
             (op (make-s32vector 16 -1)))
        (do ((r 1 (fx+ r 1))) ((fx>= r 8))
          (u32vector-set! ht (fx* r 2) (fx+ 100 r))
          (u32vector-set! ht (fx+ (fx* r 2) 1) (fx+ 200 r))
          (f32vector-set! hm (fx* r 4) 0.90)
          (f32vector-set! hm (fx+ (fx* r 4) 1) 0.05))
        (let-values (((vn _br _el)
                      (build-entropy-tree! 42 ht hm 8 ot op 8 18.0 25.0
                        (lambda (B) (cond ((fx<= B 2) 1.2) ((fx<= B 4) 1.5) (else 1.65)))
                        #f #f 0.02 0.60 1.0 65536 #f #t #f 0.85 65536 #t)))
          (check (fx> vn 1) => #t))
        ;; Pre-diffusion (sunk-cost-post-diff? = #f) still respects max-obs-frac = 0.60
        (let-values (((vn2 _br2 _el2)
                      (build-entropy-tree! 42 ht hm 8 ot op 8 18.0 25.0
                        (lambda (B) (cond ((fx<= B 2) 1.2) ((fx<= B 4) 1.5) (else 1.65)))
                        #f #f 0.02 0.60 1.0 65536 #f #f #f 0.85 65536 #t)))
          (check vn2 => 1)))
      ;; Demand-driven horizon stays at M=8 quantum until sat-streak >= 3
      (check (dflash-super-wave-block-size 16 8 5 4 0 16) => 8)
      (check (dflash-super-wave-block-size 16 8 8 4 2 16) => 8)
      (check (dflash-super-wave-block-size 16 8 8 4 3 16) => 16)
      (check (dflash-super-wave-block-size 16 16 5 4 0 16) => 8)
      ;; Q4_0 K-major software-prefetched hot-MoE AST tiles registered & emitted cleanly
      (let* ((ast (emit-kmajor-prefetch-moe-tiles-ast))
             (txt (object->string ast)))
        (check (fx>= (length ast) 7) => #t)
        (check (not (not (string-contains txt "mg_moe_gu_ind_hot_kmajor_pf_w8_f32_q4_0"))) => #t)
        (check (not (not (string-contains txt "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q4_0"))) => #t)))

    (test-case "Bellman geometric renewal-reward B=8->16 horizon promotion & hysteresis"
      ;; Moderate prose acceptance (p=0.68): 1 + p^8 = 1.046 << 0.94 * cost -> stays strictly at B=8
      (check (dflash-bellman-horizon-block-size 16 8 4 5 0 0.68 1.86 2.85 0.44 16) => 8)
      ;; High code acceptance (p=0.90): 1 + p^8 = 1.430 > 0.94 * 1.430 = 1.344 -> promotes to B=16
      (check (dflash-bellman-horizon-block-size 16 8 6 5 0 0.90 1.86 2.85 0.44 16) => 16)
      ;; Hysteresis at B=16: single dip in need-k while emp-p stays 0.89 stays at B=16 (no thrash)
      (check (dflash-bellman-horizon-block-size 16 16 6 6 0 0.89 1.86 2.85 0.44 16) => 16)
      ;; Real drop in acceptance (p=0.72, need-k=5) demotes cleanly back to B=8
      (check (dflash-bellman-horizon-block-size 16 16 5 6 0 0.72 1.86 2.85 0.44 16) => 8)
      ;; Hard verify cap <= 8 is never exceeded even at p=0.99
      (check (dflash-bellman-horizon-block-size 16 8 8 6 5 0.99 1.86 2.85 0.44 8) => 8)
      ;; Sustained saturation streak >= 3 still promotes cleanly
      (check (dflash-bellman-horizon-block-size 16 8 8 3 3 0.80 1.86 2.85 0.44 16) => 16)
      ;; Zero-prior-starvation single-wave UCB calibration probe when tau16 is uncalibrated
      (check (dflash-bellman-horizon-block-size 16 8 6 3 0 0.88 2.01 4.45 0.35 16 #f) => 16)
      ;; Once calibrated with a genuinely high tau16=4.45, Bellman stays/demotes strictly at B=8
      (check (dflash-bellman-horizon-block-size 16 8 6 3 0 0.88 2.01 4.45 0.35 16 #t) => 8)
      (check (dflash-bellman-horizon-block-size 16 16 6 4 0 0.88 2.01 4.45 0.35 16 #t) => 8)
      ;; Uncalibrated low-acceptance prose (p=0.68) never probes B=16
      (check (dflash-bellman-horizon-block-size 16 8 6 4 0 0.68 2.01 4.45 0.35 16 #f) => 8))

    (test-case "Wide-verify v16 K-major MoE tiles and linear read-only GDN narrow kernel AST"
      ;; Strictly disjoint [9..16] admissibility for K-major BN=32 v16 Hot-MoE
      (check (wavefront-coal-hot-km-w8-v16-admissible? 8  2816 704) => #f)
      (check (wavefront-coal-hot-km-w8-v16-admissible? 9  2816 704) => #t)
      (check (wavefront-coal-hot-km-w8-v16-admissible? 16 2816 704) => #t)
      (check (wavefront-coal-hot-km-w8-v16-admissible? 17 2816 704) => #f)
      (check (wavefront-coal-hot-km-w8-v16-admissible? 16 2816 700) => #f)
      ;; All 7 dual-tier K-major v16 MoE kernels emitted cleanly
      (let* ((ast (emit-kmajor-prefetch-moe-v16-tiles-ast))
             (txt (object->string ast)))
        (check (length ast) => 7)
        (check (not (not (string-contains txt "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f32_q4_k"))) => #t)
        (check (not (not (string-contains txt "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f32_q4_0"))) => #t)
        (check (not (not (string-contains txt "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q8_0"))) => #t)
        (check (not (not (string-contains txt "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q4_0"))) => #t)
        (check (not (not (string-contains txt "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q5_0"))) => #t)
        (check (not (not (string-contains txt "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q4_k"))) => #t)
        (check (not (not (string-contains txt "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q6_k"))) => #t))
      ;; Fused read-only narrow GDN kernel supports linear-RO (is_tree_m == 0) without 2-pass fallback
      (let* ((gast (emit-moe-gdn-decode-tiles-ast))
             (gtxt (object->string gast)))
        (check (not (not (string-contains gtxt "mg_gdn_recurrence_tree_narrow_b"))) => #t)
        (check (not (not (string-contains gtxt "is_tree_m"))) => #t)))

    (test-case "Dense 4B vs MoE 26B roofline separation: warp-barrier, WKS-SK4, MOP cache, B<=16 GDN"
      ;; 1. 5-backend portable (warp-barrier) / .warp-sync lowering
      (for-each
        (lambda (L)
          (let ((ws (.call L .warp-sync)))
            (check (pair? ws) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              VulkanTileLowering. AscendTileLowering.))
      (let ((msl-wb (emit-msl-sexpr (list 'msl-unit ((.@ Q4GpuWksSplitKLinearOp. .emit-ast) MetalTileLowering.)))))
        (check (not (not (string-contains msl-wb "mg_qmm_q4gpu_wks_sk_m8"))) => #t)
        (check (not (not (string-contains msl-wb "simdgroup_barrier(mem_flags::mem_threadgroup)"))) => #t)
        ;; Epilogue full threadgroup_barrier must guard sB -> sC alias
        (check (not (not (string-contains msl-wb "threadgroup_barrier(mem_flags::mem_threadgroup)"))) => #t))
      ;; 2. Wide-N RMSNorm+GLU unfusing guard at B in [3..4] (preserves small-N N=2112, unfuses N=9216)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 3 2112 #t #f) => #t)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 4 2112 #t #f) => #t)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 3 9216 #t #f) => #f)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 4 9216 #t #f) => #f)
      ;; 3. CLOS-MOP 3-arg generation-scoped cache equivalence across linear & GLU planners
      (let ((p1 (resolve-linear-dispatch-plan/cached MetalTileLowering. Q4_0PackedWeightFormat. BatchSmallM8Regime. 2560 9216 8 #t 1048576))
            (p2 (plan-linear-dispatch MetalTileLowering. Q4_0PackedWeightFormat. BatchSmallM8Regime. 2560 9216 8 #t 1048576)))
        (check (tile-linear-dispatch-plan-kernel-sym p1) => (tile-linear-dispatch-plan-kernel-sym p2))
        (check (tile-linear-dispatch-plan-gx p1) => (tile-linear-dispatch-plan-gx p2)))
      (let ((g1 (resolve-glu-dispatch-plan/cached MetalTileLowering. Q4_0PackedWeightFormat. BatchSmallM8Regime. 9216 8))
            (g2 (plan-glu-dispatch MetalTileLowering. Q4_0PackedWeightFormat. BatchSmallM8Regime. 9216 8)))
        (check (tile-glu-dispatch-plan-kernel-sym g1) => (tile-glu-dispatch-plan-kernel-sym g2)))
      ;; 4. Non-PLE GDN scales to B <= 16 with zero register-spill (dead K_ch/Q_ch SRAM reuse)
      (check (jacobi-ro-gdn-linear-ple-admissible? #t 16 #f #f) => #t)
      (check (jacobi-ro-gdn-linear-ple-admissible? #t 16 #f #t) => #t)
      (check (jacobi-ro-gdn-linear-ple-admissible? #t 17 #f #f) => #f)
      (check (jacobi-ro-gdn-linear-ple-admissible? #t 8  #t #f) => #t)
      (check (jacobi-ro-gdn-linear-ple-admissible? #t 9  #t #f) => #f)
      (let* ((gast (emit-moe-gdn-decode-tiles-ast))
             (gtxt (object->string gast))
             (htxt (object->string (emit-hc-ssm-pre-ast))))
        (check (not (not (string-contains gtxt "A_qk 256"))) => #t)
        (check (not (string-contains gtxt "p0_reg")) => #t)
        (check (not (string-contains gtxt "y0_reg")) => #t)
        (check (not (not (string-contains htxt "(array-decl float raw 16)"))) => #t)))

    (test-case "UCB optimistic B=16 lower-confidence bound, dense residency, & Bellman horizon closure"
      ;; 1. Optimistic UCB LCB active ONLY when active-bd >= 16 AND uncalibrated
      (check (fl< (flabs (fl- (dflash-ucb-effective-tau16 1.88 2.85 16 #f) (fl* 1.88 1.12))) 1e-6) => #t)
      (check (fl< (flabs (fl- (dflash-ucb-effective-tau16 1.88 2.85 16 #t) 2.85)) 1e-6) => #t)
      (check (fl< (flabs (fl- (dflash-ucb-effective-tau16 1.88 2.85 8  #f) 2.85)) 1e-6) => #t)
      ;; Never inflates a genuine silicon tau16 that is already below 1.12 * tau8
      (check (fl< (flabs (fl- (dflash-ucb-effective-tau16 1.88 2.05 16 #f) 2.05)) 1e-6) => #t)
      ;; Always monotone >= tau8
      (check (fl>= (dflash-ucb-effective-tau16 2.10 1.50 16 #f) 2.10) => #t)
      ;; 2. Bellman horizon with sat-streak >= 2, calibrated fast silicon tau16, anti-thrash hysteresis, and zero-starvation cold-arm probe
      (check (dflash-bellman-horizon-block-size 16 8 8 3 2 0.77 1.88 2.85 0.25 16 #f) => 16)
      (check (dflash-bellman-horizon-block-size 16 8 6 4 0 0.82 1.88 2.41 0.25 16 #t) => 16)
      (check (dflash-bellman-horizon-block-size 16 8 6 4 0 0.82 1.88 3.40 0.25 16 #t) => 8)
      (check (dflash-bellman-horizon-block-size 16 8 6 4 0 0.82 1.88 2.85 0.25 16 #f) => 16)
      (check (dflash-bellman-horizon-block-size 16 8 4 2 0 0.72 1.88 2.85 0.25 16 #f) => 16)
      (check (dflash-bellman-horizon-block-size 16 8 6 4 0 0.68 1.88 2.85 0.25 16 #f) => 8)
      ;; Anti-thrash hysteresis: retains B=16 on calibrated real-silicon tau16=2.20 / tau8=1.64 at p=0.72,
      ;; while demoting cleanly to B=8 on sustained high-entropy prose (p=0.64, max-need-k <= 6).
      (check (dflash-bellman-horizon-block-size 16 16 5 8 0 0.72 1.64 2.20 0.35 16 #t) => 16)
      (check (dflash-bellman-horizon-block-size 16 16 5 8 0 0.64 1.64 2.20 0.35 16 #t) => 8)
      ;; 3. Fail-closed %dflash-inram-strided? on non-program #f
      (check (%dflash-inram-strided? #f) => #f)
      ;; 4. Decoupled verify cap admits B=16 for dense/In-RAM while preserving Over-RAM cliff
      (check (dflash-decoupled-verify-cap #t 16 16 8) => 16)
      (check (dflash-decoupled-verify-cap #f 16 16 8) => 8))

    (test-case "Contiguous Q4_0_GPU FR-Spec target shortlist, fused DFlash Top-2, & WKS Split-K m16"
      ;; 1. Contiguous Q4_0_GPU shortlist strictly admits Q4_0 (tt=2), 2<=B<=16, H%64==0, matching lengths
      (check (lmhead-shortlist-q4gpu-admissible? #t 10 65536 11 65536 262144 2 2816 8)  => #t)
      (check (lmhead-shortlist-q4gpu-admissible? #t 10 65536 11 65536 262144 2 2816 16) => #t)
      (check (lmhead-shortlist-q4gpu-admissible? #t 10 65536 11 65536 262144 2 2816 2)  => #t)
      ;; Fail-closed on Q6_K (tt=14), B=1, B>16, mismatched lengths, or disabled shortlist
      (check (lmhead-shortlist-q4gpu-admissible? #t 10 65536 11 65536 262144 14 2816 8) => #f)
      (check (lmhead-shortlist-q4gpu-admissible? #t 10 65536 11 65536 262144 2 2816 1)  => #f)
      (check (lmhead-shortlist-q4gpu-admissible? #t 10 65536 11 65536 262144 2 2816 17) => #f)
      (check (lmhead-shortlist-q4gpu-admissible? #t 10 88064 11 65536 262144 2 2816 8)  => #f)
      (check (lmhead-shortlist-q4gpu-admissible? #f 10 65536 11 65536 262144 2 2816 8)  => #f)
      ;; 2. Kernel AST emission & safety invariants across Metal/CUDA lowerings
      (let* ((qtxt (object->string (emit-gpu-quant-tiles-ast)))
             (stxt (object->string (emit-split-k-quant-tiles-ast)))
             (dtxt (object->string (emit-dflash-block-diffusion-tiles-ast))))
        (check (not (not (string-contains qtxt "mg_lmhead_q4gpu_frspec_m8"))) => #t)
        (check (not (not (string-contains qtxt "mg_lmhead_q4gpu_frspec_m16"))) => #t)
        (check (not (not (string-contains stxt "mg_qmm_q4gpu_wks_sk_m16"))) => #t)
        (check (not (not (string-contains dtxt "mg_dflash_lmhead_q4gpu_top2_m8"))) => #t)
        (check (not (not (string-contains dtxt "mg_dflash_lmhead_q4gpu_top2_m16"))) => #t)
        (check (not (not (string-contains dtxt "mg_dflash_lmhead_top2_merge_b"))) => #t)
        ;; Full MSL lowering & epilogue aliasing safety for Q4_0_GPU FR-Spec & WKS-m16 kernels
        (let ((msl-wks16 (emit-msl-sexpr (list 'msl-unit ((.@ Q4GpuWksSplitKLinearM16Op. .emit-ast) MetalTileLowering.))))
              (msl-top2  (emit-msl-sexpr (list 'msl-unit ((.@ DFlashFrSpecQ4GpuTop2Op. .emit-ast) MetalTileLowering.))))
              (msl-t2mg  (emit-msl-sexpr (list 'msl-unit ((.@ DFlashFrSpecQ4GpuTop2MergeOp. .emit-ast) MetalTileLowering.))))
              (msl-frlm  (emit-msl-sexpr (list 'msl-unit ((.@ Q4GpuTileFrSpecLmHeadOp. .emit-ast) MetalTileLowering.)))))
          (check (not (not (string-contains msl-wks16 "simdgroup_barrier(mem_flags::mem_threadgroup)"))) => #t)
          (check (not (not (string-contains msl-wks16 "threadgroup_barrier(mem_flags::mem_threadgroup)"))) => #t)
          (check (not (not (string-contains msl-top2  "simd_max"))) => #t)
          (check (not (not (string-contains msl-top2  "simd_min"))) => #t)
          (check (not (not (string-contains msl-top2  "simd_sum"))) => #t)
          (check (not (not (string-contains msl-top2  "simd_broadcast"))) => #t)
          (check (not (not (string-contains msl-t2mg  "mg_dflash_lmhead_top2_merge_b"))) => #t)
          (check (not (not (string-contains msl-frlm  "frspec_ids"))) => #t))))

    (test-case "Coalesced 4-lane magic-bias Q4_0 Cold-MoE Gate+Up kernel lowering"
      (let* ((msl-km  (emit-msl-sexpr (cons 'msl-unit (emit-kmajor-prefetch-moe-tiles-ast MetalTileLowering.))))
             (msl-v16 (emit-msl-sexpr (cons 'msl-unit (emit-kmajor-prefetch-moe-v16-tiles-ast MetalTileLowering.)))))
        (check (not (not (string-contains msl-km "mg_q4_0_4l_f32_blk"))) => #t)
        (check (not (not (string-contains msl-km "mg_moe_gu_ind_coal_16l_q4_0"))) => #t)
        (check (not (not (string-contains msl-km "1677747200u"))) => #t)
        ;; Fast 0x000F000F (`983055u`) nibble-pair extraction in K-major Q4_0 Hot-MoE unpack
        (check (not (not (string-contains msl-km "983055u"))) => #t)
        ;; Zero-extra-SRAM 1-barrier double-buffered sA on v16 cnt<=8 Q4_0/Q4_K/Q8_0/Q5_0 Hot-MoE kernels
        (check (not (not (string-contains msl-v16 "sA_cur"))) => #t)
        (check (not (not (string-contains msl-v16 "sA_nxt"))) => #t)
        (check (not (not (string-contains msl-v16 "simdgroup_barrier(mem_flags::mem_threadgroup)"))) => #t)))

    (test-case "K-Major Q6_K/Q8_0/Q5_0 m16 Pareto selection, byte-interleaved unpack, & dense B=16 priors"
      (let* ((msl-q6k (emit-msl-sexpr (cons 'msl-unit (emit-kmajor-prefetch-q6k-linear-tiles-ast MetalTileLowering.))))
             (gov-d   (create-entropy-tree-governor 2380000000.0 #f #f)))
        ;; Byte-interleaved `(0,2)/(1,3)` `0x000F000F` (`983055u`) + `0x00030003` (`196611u`) unpack
        (check (not (not (string-contains msl-q6k "983055u"))) => #t)
        (check (not (not (string-contains msl-q6k "196611u"))) => #t)
        ;; Full-vocab Q6_K LM-Head m16 and dense Q6_K/Q8_0/Q5_0 m16 symbols emitted cleanly
        (check (not (not (string-contains msl-q6k "mg_lmhead_kmajor_pf_f32_q6_k_m16"))) => #t)
        (check (not (not (string-contains msl-q6k "mg_qmm_kmajor_pf_f32_q6_k_m16"))) => #t)
        (check (not (not (string-contains msl-q6k "mg_qmm_kmajor_pf_f32_q8_0_m16"))) => #t)
        (check (not (not (string-contains msl-q6k "mg_qmm_kmajor_pf_f32_q5_0_m16"))) => #t)
        ;; Pareto Tile Solver selects K-major FP32 0-ULP m16 winners at B=16
        (check (plan-name (spec-lmhead-q6k-plan 14 16 #t 262144 2816)) => "mg_lmhead_kmajor_pf_f32_q6_k_m16")
        (check (plan-name (spec-qmm-plan 14 16 #t 2816 2816)) => "mg_qmm_kmajor_pf_f32_q6_k_m16")
        (check (plan-name (spec-qmm-plan 8  16 #t 2816 2816)) => "mg_qmm_kmajor_pf_f32_q8_0_m16")
        (check (plan-name (spec-qmm-plan 6  16 #t 2816 2816)) => "mg_qmm_kmajor_pf_f32_q5_0_m16")
        ;; Split-K K-major exemption preserves 4-arg legacy law while exempting 256t BK=128 tiles
        (check (tile-solver-lmhead-tg-overhead-penalty 'lm-head 262144 32 20) => 1.15)
        (check (tile-solver-lmhead-tg-overhead-penalty 'lm-head 262144 32 20 #t) => 1.0)
        ;; Dense B=8/B=16 silicon-calibrated governor priors stay strictly monotone
        (check (fl<= (entropy-tree-governor-tau-b8 gov-d) 2.0) => #t)
        (check (fl<= (entropy-tree-governor-tau-b16 gov-d) 2.85) => #t)
        (check (fl< (entropy-tree-governor-tau-b8 gov-d) (entropy-tree-governor-tau-b16 gov-d)) => #t)))))
