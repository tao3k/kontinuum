;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Uncached Property-Based Tests for ADR-0246 Shannon Predictive Entropy Law,
;;; BPAT Governor, Q4_0_GPU Contiguous 5-Backend Tiles, and EAGLE-3 + 72 KiB
;;; 18K FR-Spec Tree Engine (`t/yanxu/Runtime/decode/shannon-entropy-bpat-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering
        :tao3k/kontinuum/kernel/tile-pipeline/graph-ast/gpu-native-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/graph-ast/eagle-draft-tiles
        :tao3k/kontinuum/runtime/decode/gpu-native-weight-arena
        :tao3k/kontinuum/runtime/decode/eagle-tree-draft-engine)

(export shannon-entropy-bpat-pbt-test)

(def (%sexp-contains-sym? form syms)
  (cond
    ((pair? form) (or (%sexp-contains-sym? (car form) syms)
                      (%sexp-contains-sym? (cdr form) syms)))
    ((symbol? form) (and (memq form syms) #t))
    (else #f)))

(def +forbidden-vendor-syms+
  '(threadgroup threadgroup_barrier simd_sum simd_max simd_min simd_shuffle_xor
    simdgroup_float8x8 simdgroup_half8x8 __syncthreads __shared__))

(def shannon-entropy-bpat-pbt-test
  (test-suite "ADR-0246 Shannon Predictive Entropy Law, Q4_0_GPU & EAGLE-3 FR-Spec PBTs"

    (test-case "1. Shannon entropy bounds, 4-tier classification, and exact E[L(T)]"
      (let ((h-det (shannon-entropy-bits-from-probs '#f32(1.0 0.0 0.0 0.0)))
            (h-unif4 (shannon-entropy-bits-from-probs '#f32(0.25 0.25 0.25 0.25)))
            (h-logits (shannon-entropy-bits-from-logits '#f32(10.0 10.0 10.0 10.0))))
        (check (< (abs h-det) 1e-5) => #t)
        (check (< (abs (- h-unif4 2.0)) 1e-4) => #t)
        (check (< (abs (- h-logits 2.0)) 1e-4) => #t)
        (check (classify-entropy-tier 0.05) => 'tier0-deterministic)
        (check (classify-entropy-tier 0.65) => 'tier1-low-entropy-copy)
        (check (classify-entropy-tier 2.10) => 'tier2-prose-manifold)
        (check (classify-entropy-tier 4.20) => 'tier3-high-surprisal)
        ;; Exact E[L(T)] = 1 + sum_{v>=1} pi_v
        (let ((el (entropy-tree-expected-length '#f32(1.0 0.8 0.6 0.4) 4)))
          (check (< (abs (- el 2.8)) 1e-4) => #t))))

    (test-case "2. High-surprisal cold-probe blocker & Maxwell's Demon observer guard (RB-8A/8G)"
      (let ((gov (create-entropy-tree-governor 2380000000.0 #f #t)))
        ;; Cold low-confidence (`sx-ml <= 2`) probe on B=8 must be blocked (`w14` anti-speedup!)
        (check (entropy-governor-admit-cold-probe? gov 1 8 #f #f) => #f)
        ;; Hot high-confidence suffix hit (`sx-ml = 6, hot? = #t`) must be admitted
        (check (entropy-governor-admit-cold-probe? gov 6 8 #t #f) => #t)
        ;; Maxwell's Demon guard: 0.03 observer ratio (< 3% of full step) for E[L]=3.5 passes;
        ;; heavy 0.80 full-depth self-draft observer is rejected!
        (check (entropy-observer-admissible? 0.03 3.5 2.0 0.15) => #t)
        (check (entropy-observer-admissible? 0.80 3.5 2.0 0.15) => #f)
        ;; BPAT accounting: R1 0-DRAM wave (`wave-bytes-override = 0.0`) strictly reduces BPAT!
        (entropy-governor-observe-wave! gov 1 1 16.0 0.0 2380000000.0)
        (entropy-governor-observe-wave! gov 8 8 0.0 0.0 0.0)
        (let* ((st  (entropy-governor-stats gov))
               (red (cdr (assq 'bpat-reduction-x st))))
          (check (> red 5.0) => #t))))

    (test-case "3. MoE marginal-expert penalty & optimal tree construction (RB-8B/8E)"
      (let* ((toks (make-s32vector 8 0))
             (pars (make-s32vector 8 -1))
             (pis  (make-f32vector 8 0.0))
             ;; Two sibling candidates with equal prob 0.60: tok 10 adds 0 experts, tok 20 adds 6 experts
             (cands '((-1 20 0.60 6) (-1 10 0.60 0) (1 30 0.80 0))))
        (let-values (((n el _br) (entropy-build-optimal-tree! 5 cands 4 1.0 0.08 toks pars pis)))
          (check (= n 4) => #t)
          ;; Zero-marginal-expert candidate `10` MUST be prioritized over `20`!
          (check (= (s32vector-ref toks 1) 10) => #t)
          ;; Topological ordering: every non-root slot has parent < slot
          (do ((i 1 (+ i 1))) ((>= i n))
            (check (and (>= (s32vector-ref pars i) 0)
                        (< (s32vector-ref pars i) i)) => #t))
          (check (> el 2.0) => #t))))

    (test-case "4. Q4_0_GPU 1,152 B zero-bloat geometry & 5-backend portable lowering"
      (check (= +q4gpu-tile-total-bytes+ (+ +q4gpu-tile-q-bytes+ +q4gpu-tile-s-bytes+)) => #t)
      (check (= (modulo +q4gpu-tile-total-bytes+ 128) 0) => #t)
      (check (= +q4gpu-tile-total-bytes+ (* (/ (* +q4gpu-tile-n+ +q4gpu-tile-k+) 32) 18)) => #t)
      (for-each
        (lambda (L)
          (let ((ast (emit-gpu-native-quant-tiles-ast L)))
            (check (> (length ast) 6) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      ;; Portable base lowering MUST emit zero vendor GPU tokens!
      (let ((base-ast (emit-gpu-native-quant-tiles-ast TileLoweringBase.)))
        (check (%sexp-contains-sym? base-ast +forbidden-vendor-syms+) => #f)))

    (test-case "5. EAGLE-3 + 72 KiB 18K FR-Spec 5-backend lowering, budget guard & dedup (REQ-SEB-7/8)"
      (check (= (* +eagle-frspec-max-entries+ 4) 73728) => #t)
      ;; 60 MB 1-layer EAGLE-3 is admissible; 400 MB external 0.8B model is REJECTED!
      (check (eagle-budget-admissible? (* 60 1048576)) => #t)
      (check (eagle-budget-admissible? (* 400 1048576)) => #f)
      ;; FR-Spec 18K builder preserves recent unique context tokens & frequency-ranked high-ID tokens!
      (let-values (((ids cnt) (eagle-build-frspec-ids-u32
                                248320 '#s32(99001 42 99001 120005) 18432
                                '#u32(79475 135000 42 88888))))
        (check (= cnt 18432) => #t)
        (check (= (u32vector-ref ids 0) 120005) => #t)
        (check (= (u32vector-ref ids 1) 99001) => #t)
        (check (= (u32vector-ref ids 2) 42) => #t)
        ;; Frequency-ranked high-ID tokens follow live context with dedup of `42`!
        (check (= (u32vector-ref ids 3) 79475) => #t)
        (check (= (u32vector-ref ids 4) 135000) => #t)
        (check (= (u32vector-ref ids 5) 88888) => #t))
      ;; All 5 backends lower all 10 `eagle-draft-tiles.ss` kernels cleanly with zero vendor leaks in base!
      (for-each
        (lambda (L)
          (let ((ast (emit-eagle-draft-tiles-ast L)))
            (check (= (length ast) 10) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (let ((base-ast (emit-eagle-draft-tiles-ast TileLoweringBase.)))
        (check (%sexp-contains-sym? base-ast +forbidden-vendor-syms+) => #f)))

    (test-case "6. KEG3 1-Layer EAGLE-3 payload codec & 110 MiB headroom guard (REQ-SEB-8)"
      ;; OpenJEV-4B (`H=2560, I_d=1536`) in Q8_0 (~47.4 MiB) and Q4_0 (~25.1 MiB)
      (let ((sz-q8 (eagle-keg3-payload-bytes 2560 1536 +eagle-dt-q8-0+))
            (sz-q4 (eagle-keg3-payload-bytes 2560 1536 +eagle-dt-q4-0+))
            (sz-g4 (eagle-keg3-payload-bytes 2816 2048 +eagle-dt-q8-0+))
            (sz-big (eagle-keg3-payload-bytes 4096 8192 +eagle-dt-q8-0+)))
        (check (> sz-q8 40000000) => #t)
        (check (< sz-q8 55000000) => #t)
        (check (> sz-q4 20000000) => #t)
        (check (< sz-q4 30000000) => #t)
        (check (eagle-budget-admissible? sz-q8) => #t)
        (check (eagle-budget-admissible? sz-q4) => #t)
        (check (eagle-budget-admissible? sz-g4) => #t)
        ;; Oversized draft layer (`> 110 MiB`) MUST be rejected!
        (check (eagle-budget-admissible? sz-big) => #f)
        ;; Invalid non-32-aligned dims or unsupported quant type return 0
        (check (= (eagle-keg3-payload-bytes 2561 1536 +eagle-dt-q8-0+) 0) => #t)
        (check (= (eagle-keg3-payload-bytes 2560 1536 99) 0) => #t)))))
