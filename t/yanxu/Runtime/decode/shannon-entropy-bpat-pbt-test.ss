;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Uncached Property-Based Tests for ADR-0246 Shannon Predictive Entropy Law,
;;; BPAT Governor, Q4_0_GPU Contiguous 5-Backend Tiles, and EAGLE-3 + 72 KiB
;;; 18K FR-Spec Tree Engine (`t/yanxu/Runtime/decode/shannon-entropy-bpat-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call .cc)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/split-k-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/ordered-spine-fused-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/mimo-dark-slot-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/banked-gdn-mimo-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-gdn-decode-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/epistemic-super-attn-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/eagle-draft-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/dflash-block-diffusion-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/eagle-distill-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/grouped-verify-attn-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        :tao3k/kontinuum/runtime/wavefront/moe-certified-sparse-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier
        :tao3k/kontinuum/runtime/wavefront/mimo-dark-slot-scheduler
        :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-bottleneck-runtime
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-tree-draft-engine
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-self-distiller
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-bottleneck-distiller
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-safetensors-loader
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/types
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder)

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
          (let ((ast (emit-gpu-quant-tiles-ast L)))
            (check (= (length ast) 16) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      ;; Portable base lowering MUST emit zero vendor GPU tokens!
      (let ((base-ast (emit-gpu-quant-tiles-ast TileLoweringBase.)))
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
      ;; All 5 backends lower all 13 `eagle-draft-tiles.ss` kernels cleanly with zero vendor leaks in base!
      (for-each
        (lambda (L)
          (let ((ast (emit-eagle-draft-tiles-ast L)))
            (check (= (length ast) 14) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (let ((base-ast (emit-eagle-draft-tiles-ast TileLoweringBase.)))
        (check (%sexp-contains-sym? base-ast +forbidden-vendor-syms+) => #f)))

    (test-case "6. KEG3 1-Layer GQA Attention + SwiGLU codec, Draft KV & 110 MiB guard (REQ-SEB-8)"
      ;; OpenJEV-4B (`H=2560, I_d=1024, n_q=8, n_kv=2, hd=128`) in Q8_0 (~47.9 MiB) and Q4_0 (~25.4 MiB)
      (let ((sz-q8  (eagle-keg3-payload-bytes 2560 1024 +eagle-dt-q8-0+ 8 2 128))
            (sz-q4  (eagle-keg3-payload-bytes 2560 1024 +eagle-dt-q4-0+ 8 2 128))
            (sz-g4  (eagle-keg3-payload-bytes 2816 1024 +eagle-dt-q8-0+ 8 2 128))
            (sz-big (eagle-keg3-payload-bytes 4096 8192 +eagle-dt-q8-0+ 8 2 128))
            (kv-sz  (eagle-draft-kv-bytes 2 128 4096)))
        (check (= kv-sz (* 2 4112 256 4)) => #t)
        (check (> sz-q8 48000000) => #t)
        (check (< sz-q8 52000000) => #t)
        (check (> sz-q4 25000000) => #t)
        (check (< sz-q4 28000000) => #t)
        (check (eagle-budget-admissible? sz-q8 (+ kv-sz 2500000)) => #t)
        (check (eagle-budget-admissible? sz-q4 (+ kv-sz 2500000)) => #t)
        (check (eagle-budget-admissible? sz-g4 (+ kv-sz 2500000)) => #t)
        ;; Oversized draft layer (`> 110 MiB`) MUST be rejected!
        (check (eagle-budget-admissible? sz-big kv-sz) => #f)
        ;; Invalid non-32-aligned dims, bad GQA ratio, or unsupported quant type return 0
        (check (= (eagle-keg3-payload-bytes 2561 1024 +eagle-dt-q8-0+ 8 2 128) 0) => #t)
        (check (= (eagle-keg3-payload-bytes 2560 1024 +eagle-dt-q8-0+ 7 2 128) 0) => #t)
        (check (= (eagle-keg3-payload-bytes 2560 1024 99 8 2 128) 0) => #t)
        ;; File size includes 48 B header + payload + trailing 16K FR-Spec table
        (check (= (eagle-keg3-file-bytes 2560 1024 +eagle-dt-q4-0+ 8 2 128 16384)
                  (+ 48 sz-q4 65536)) => #t)))

    (test-case "7. Q4_0 narrow-batch LM-Head enforces FP32 0-ULP & Pareto B=4/8/16 dispatch"
      (check (plan-name (spec-lmhead-q6k-plan 2 4  #t 248320 2560)) => "mg_lmhead_spec_q4_0_m4")
      (check (plan-name (spec-lmhead-q6k-plan 2 8  #t 248320 2560)) => "mg_lmhead_pk_v8_f32_q4_0")
      (check (plan-name (spec-lmhead-q6k-plan 2 16 #t 248320 2560)) => "mg_lmhead_pk_v16_f32_q4_0"))

    (test-case "8. Pure-Scheme Safetensors EAGLE-3 loader, IEEE-754 codecs, d2t FR-Spec & direct-2H fold"
      ;; 8A. IEEE-754 F16 / BF16 / F32 bit codecs
      (check (< (abs (- (ieee754-f16-u16->flonum (ieee754-flonum->f16-u16 -2.5)) -2.5)) 1e-4) => #t)
      (check (< (abs (- (ieee754-f16-u16->flonum (ieee754-flonum->f16-u16 0.125)) 0.125)) 1e-5) => #t)
      (check (< (abs (- (ieee754-bf16-u16->flonum #x3F80) 1.0)) 1e-6) => #t)
      (check (< (abs (- (ieee754-bf16-u16->flonum #xC020) -2.5)) 1e-5) => #t)
      (check (< (abs (- (ieee754-f32-u32->flonum #x3FC00000) 1.5)) 1e-6) => #t)
      ;; 8B. Synthetic official HuggingFace direct-2H `.safetensors` + `I64 d2t` -> canonical `KEG3`
      (let* ((join-comma (lambda (xs) (if (null? xs) "" (let lp ((r (cdr xs)) (acc (car xs)))
                                                          (if (null? r) acc (lp (cdr r) (string-append acc "," (car r))))))))
             (mk-st
               (lambda (specs)
                 (let* ((off 0)
                        (parts '())
                        (jparts
                          (map (lambda (sp)
                                 (let* ((nm (car sp)) (dt (cadr sp)) (sh (caddr sp)) (bs (cadddr sp))
                                        (nb (u8vector-length bs)) (s0 off) (s1 (+ off nb)))
                                   (set! off s1)
                                   (set! parts (cons bs parts))
                                   (string-append
                                     "\"" nm "\":{\"dtype\":\"" dt "\",\"shape\":["
                                     (join-comma (map number->string sh))
                                     "],\"data_offsets\":[" (number->string s0) "," (number->string s1) "]}")))
                               specs))
                        (hdr-u8 (string->bytes (string-append "{" (join-comma jparts) "}")))
                        (hlen   (u8vector-length hdr-u8))
                        (out    (make-u8vector (+ 8 hlen off) 0)))
                   (u8vector-set! out 0 (fxand hlen #xFF))
                   (u8vector-set! out 1 (fxand (fxarithmetic-shift-right hlen 8) #xFF))
                   (u8vector-set! out 2 (fxand (fxarithmetic-shift-right hlen 16) #xFF))
                   (u8vector-set! out 3 (fxand (fxarithmetic-shift-right hlen 24) #xFF))
                   (subu8vector-move! hdr-u8 0 hlen out 8)
                   (let ((p (+ 8 hlen)))
                     (for-each (lambda (b)
                                 (let ((n (u8vector-length b)))
                                   (subu8vector-move! b 0 n out p)
                                   (set! p (+ p n))))
                               (reverse parts)))
                   out)))
             (mk-f16 (lambda (cnt val)
                       (let ((u (make-u8vector (* cnt 2) 0)) (b (ieee754-flonum->f16-u16 val)))
                         (do ((i 0 (+ i 1))) ((>= i cnt) u)
                           (u8vector-set! u (* i 2) (fxand b #xFF))
                           (u8vector-set! u (+ (* i 2) 1) (fxand (fxarithmetic-shift-right b 8) #xFF))))))
             (mk-bf16 (lambda (cnt bits)
                        (let ((u (make-u8vector (* cnt 2) 0)))
                          (do ((i 0 (+ i 1))) ((>= i cnt) u)
                            (u8vector-set! u (* i 2) (fxand bits #xFF))
                            (u8vector-set! u (+ (* i 2) 1) (fxand (fxarithmetic-shift-right bits 8) #xFF))))))
             (mk-f32-one (lambda (cnt)
                           (let ((u (make-u8vector (* cnt 4) 0)))
                             (do ((i 0 (+ i 1))) ((>= i cnt) u)
                               (u8vector-set! u (+ (* i 4) 2) #x80)
                               (u8vector-set! u (+ (* i 4) 3) #x3F)))))
             (mk-i64 (lambda (vals)
                       (let* ((n (length vals)) (u (make-u8vector (* n 8) 0)))
                         (let lp ((xs vals) (i 0))
                           (if (null? xs) u
                             (let ((v (car xs)))
                               (u8vector-set! u (* i 8) (fxand v #xFF))
                               (u8vector-set! u (+ (* i 8) 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
                               (lp (cdr xs) (+ i 1))))))))
             ;; Direct-2H official EAGLE-3: H=64, I_d=64, n_q=2, n_kv=1, hd=32 -> q_dim=64, kv_dim=32
             (st-dir2h
               (mk-st (list
                        (list "fc.weight"                          "F16"  '(64 192) (mk-f16 (* 64 192) 0.5))
                        (list "midlayer.input_layernorm.weight"    "F32"  '(64)     (mk-f32-one 64))
                        (list "midlayer.hidden_norm.weight"        "F32"  '(64)     (mk-f32-one 64))
                        (list "midlayer.self_attn.q_proj.weight"   "F16"  '(64 128) (mk-f16 (* 64 128) 0.25))
                        (list "midlayer.self_attn.k_proj.weight"   "F16"  '(32 128) (mk-f16 (* 32 128) -0.25))
                        (list "midlayer.self_attn.v_proj.weight"   "F16"  '(32 128) (mk-f16 (* 32 128) 0.5))
                        (list "midlayer.self_attn.o_proj.weight"   "BF16" '(64 64)  (mk-bf16 (* 64 64) #x3F00))
                        (list "midlayer.post_attention_layernorm.weight" "F32" '(64) (mk-f32-one 64))
                        (list "midlayer.mlp.gate_proj.weight"      "BF16" '(64 64)  (mk-bf16 (* 64 64) #x3F00))
                        (list "midlayer.mlp.up_proj.weight"        "BF16" '(64 64)  (mk-bf16 (* 64 64) #x3F00))
                        (list "midlayer.mlp.down_proj.weight"      "BF16" '(64 64)  (mk-bf16 (* 64 64) #x3F00))
                        (list "norm.weight"                        "F32"  '(64)     (mk-f32-one 64))
                        ;; d2t offsets: tid[i] = i + d2t[i] -> [100, 200, 300, 500]
                        (list "d2t"                                "I64"  '(4)      (mk-i64 '(100 199 298 497))))))
             (keg (eagle-safetensors->keg3-u8vector st-dir2h 64 2048 +eagle-dt-q4-0+ 2 1 32 1000000.0))
             (hdr (and keg (eagle-keg3-parse-header keg 64))))
        (check (safetensors-buffer? st-dir2h) => #t)
        (check (u8vector? keg) => #t)
        (check (safetensors-buffer? keg) => #f)
        (check (eagle-keg3-header? hdr) => #t)
        (check (eagle-keg3-header-flags hdr) => +eagle-flag-direct-2h-qkv+)
        (check (eagle-keg3-header-frspec-cnt hdr) => 4)
        (let ((fr (eagle-keg3-extract-frspec-u32 keg (+ +eagle-keg3-header-bytes+ (eagle-keg3-header-weight-bytes hdr)) 4)))
          (check (u32vector-ref fr 0) => 100)
          (check (u32vector-ref fr 1) => 200)
          (check (u32vector-ref fr 2) => 300)
          (check (u32vector-ref fr 3) => 500))
        ;; Wrong expected hidden dimension MUST fail closed (`#f`)
        (check (eagle-safetensors->keg3-u8vector st-dir2h 128 2048 +eagle-dt-q4-0+ 2 1 32 1000000.0) => #f)))

    (test-case "9. Grouped Verify GQA (`T_BLK=8`, `8x` KV reuse) 5-backend lowering"
      (for-each
        (lambda (L)
          (let ((ast (emit-grouped-verify-attn-tiles-ast L)))
            (check (= (length ast) 3) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (let ((base-ast (emit-grouped-verify-attn-tiles-ast TileLoweringBase.)))
        (check (%sexp-contains-sym? base-ast +forbidden-vendor-syms+) => #f)))

    (test-case "10. Zero-Legacy Purge Gate (ADR-0246 Theorems 16-18): Dead & Refuted Kernels Absent"
      (let* ((all-ast (emit-graph-batch-core-ast))
             (knames  (map (lambda (f) (and (pair? f) (pair? (cdr f)) (cadr f))) all-ast)))
        ;; Legacy wide-batch, coal-amx, unused router_sel_b1, N-major Q4GpuVec, dead Q4_0 Lloyd pruner,
        ;; reg-spilled m8 register kernels, and silicon-refuted kernels MUST be absent!
        (for-each
          (lambda (dead-k)
            (check (memq dead-k knames) => #f))
          '(mg_qmm_mv4_2d mg_glu_mv4_2d mg_qmm_mv8_nr1 mg_glu_mv8_nr1 mg_lmhead_mv4_2d
            mg_qmm_sb mg_glu_sb mg_lmhead_sb mg_router_sel_b1
            mg_qmm_q4vec_m4 mg_qmm_q4vec_m8 mg_glu_q4vec_m4 mg_glu_q4vec_m8
            mg_qmm_q4reg_m8 mg_glu_q4reg_m8 mg_lmhead_q4reg_m8
            mg_q40_compute_wmean mg_q40_pack_lm3_plane mg_lmhead_q40_lm3_prune_m1
            mg_qmm_coal_amx_q4_0 mg_ffn_gate_screen_exact_q4_0 mg_pack_q2_lm64_from_q4_0))
        ;; Active Shannon-entropy-first Pareto kernels MUST be present!
        (for-each
          (lambda (live-k)
            (check (and (memq live-k knames) #t) => #t))
          '(mg_pack_q4_gpu_tile mg_qmm_q4reg_m4 mg_qmm_q4gpu_m8 mg_qmm_q4gpu_m16
            mg_glu_q4reg_m4 mg_glu_q4gpu_m8 mg_glu_q4gpu_m16
            mg_lmhead_q4reg_m4 mg_lmhead_q4gpu_m8 mg_lmhead_q4gpu_m16
            mg_qmm_f32_dual_concat_b
            mg_gqa_vgrp_d128_b mg_gqa_vgrp_d256_b mg_gqa_vgrp_d512_b
            mg_eagle_draft_gqa_attn_b1 mg_eagle_select_tok_b1 mg_distill_adamw_step mg_lmhead_shortlist))))

    (test-case "11. Pure-Scheme 5-Backend Full-BPTT Distiller & 1-CB Rollout Invariants (Theorem 17)"
      ;; 5-backend portable lowering of all 15 GPU distiller kernels + 14 draft kernels (zero vendor tokens!)
      (for-each
        (lambda (L)
          (check (= (length (emit-eagle-distill-tiles-ast L)) 15) => #t)
          (check (= (length (emit-eagle-draft-tiles-ast L)) 14) => #t))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-eagle-distill-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      (check (%sexp-contains-sym? (emit-eagle-draft-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      ;; Off-peak distiller workspace <= 768 MiB & runtime KEG3 I_d=1536 (Q4/Q8) <= 110 MiB!
      (let ((ws-1536 (eagle-distiller-workspace-bytes 2560 1536 8 2 128 64 6144))
            (k4-1536 (eagle-keg3-payload-bytes 2560 1536 +eagle-dt-q4-0+ 8 2 128 +eagle-flag-direct-2h-qkv+))
            (k8-1536 (eagle-keg3-payload-bytes 2560 1536 +eagle-dt-q8-0+ 8 2 128 +eagle-flag-direct-2h-qkv+))
            (kv-b    (eagle-draft-kv-bytes 2 128)))
        (check (<= ws-1536 +eagle-distill-max-workspace-bytes+) => #t)
        (check (eagle-budget-admissible? k4-1536 (+ kv-b 2621440)) => #t)
        (check (eagle-budget-admissible? k8-1536 (+ kv-b 2621440)) => #t))
      ;; Frequency table builder preserves frequency ordering and deduplicates cleanly
      (let* ((ch1 (make-eagle-distill-chunk 6 4 (u32vector 900 42 42 900 42 7)
                                            (make-f32vector 24 0.0) (make-f32vector 24 0.0)
                                            (make-f32vector 24 0.0) (make-f32vector 24 0.0)))
             (ft  (eagle-distiller-build-freq-table (list ch1) 1024 8)))
        (check (= (u32vector-length ft) 8) => #t)
        (check (= (u32vector-ref ft 0) 42) => #t)
        (check (= (u32vector-ref ft 1) 900) => #t)
        (check (= (u32vector-ref ft 2) 7) => #t)))

    (test-case "12. Composable POO Rollout Topology Algebra & Ancestor-Mask Compiler (Theorem 18)"
      ;; Entropy policy dynamically selects the matching POO topology prototype
      (check (.@ (.call EagleEntropyTopologyPolicy. .select-topology 0.5 8) topology-id) => 'deep-spine)
      (check (.@ (.call EagleEntropyTopologyPolicy. .select-topology 1.5 8) topology-id) => 'balanced-branch)
      (check (.@ (.call EagleEntropyTopologyPolicy. .select-topology 2.8 8) topology-id) => 'bushy-prose)
      (check (.@ (.call EagleEntropyTopologyPolicy. .select-topology 4.8 8) topology-id) => 'narrow-probe)
      ;; Hardware bounds: every compiled edge obeys dst < 16 and n-anc <= 4; 5-deep chain drops >4-anc step!
      (let ((p-deep (.@ EagleDeepSpineTopology. compiled-plan))
            (p-over (compile-eagle-rollout-plan '((0 . 0) (1 . 0) (2 . 0) (3 . 0) (4 . 0) (5 . 0)))))
        (check (= (vector-length p-deep) 5) => #t)
        ;; 6th linear edge exceeds 4-byte hardware anc_packed -> automatically filtered out!
        (check (= (vector-length p-over) 5) => #t)
        ;; Step 5 ancestor mask packs slots (2 3 4 5) -> 0x05040302 = 84148994
        (check (= (vector-ref (vector-ref p-deep 4) 3) #x05040302) => #t)
        (check (= (vector-ref (vector-ref p-deep 4) 4) 4) => #t))
      ;; Native POO `.cc` composition override works seamlessly without engine edits!
      (let* ((custom-topo (.cc EagleBushyProseTopology.
                            topology-id: 'custom-wide
                            edges: '((0 . 0) (0 . 1) (0 . 2) (1 . 0))))
             (custom-pol  (.cc EagleEntropyTopologyPolicy. bushy-topology: custom-topo)))
        (check (.@ (.call custom-pol .select-topology 3.0 8) topology-id) => 'custom-wide)
        (check (= (vector-length (.call custom-pol .select-plan 3.0 8)) 4) => #t)))

    (test-case "13. Idempotent Canonical Quotient-Space Verification & Live BPAT Coupling"
      (let* ((even-norm (lambda (tok) (* (quotient tok 2) 2)))
             (gov       (create-entropy-tree-governor 2380000000.0 #f #t))
             (draft-can '(10 20 30 40 50 60))
             (targ-syn  '(10 21 31 40 51 61))
             (kls       '(0  12 18 0  15 11))
             (q-res     (entropy-governor-verify-and-observe-quotient-wave!
                          gov 'canonical-quotient-zero-ulp even-norm
                          draft-can targ-syn kls 50 28.0 0.8 2380000000.0 0.0 5.5))
             (bad-res   (entropy-governor-verify-and-observe-quotient-wave!
                          gov 'canonical-quotient-zero-ulp even-norm
                          '(10 21 30) '(10 21 30) '(0 0 0) 50 28.0 0.8))
             (st        (entropy-governor-stats gov)))
        ;; Canonical synonym wave commits all 6 tokens (3.0x over strict 2) with exact KV==transcript
        (check (.@ q-res status) => 'admitted-canonical-quotient-chain)
        (check (.@ q-res accepted-count) => 6)
        (check (.@ q-res state-transcript-match?) => #t)
        ;; Non-idempotent raw draft token 21 != N(21)=20 rejected fail-closed without polluting BPAT
        (check (.@ bad-res status) => 'non-idempotent-raw-draft-rejected)
        (check (.@ bad-res accepted-count) => 0)
        (check (cdr (assq 'quotient-waves st)) => 1)
        (check (cdr (assq 'quotient-rejected st)) => 1)
        (check (cdr (assq 'quotient-extra-toks st)) => 4)
        (check (> (cdr (assq 'bpat-reduction-x st)) 5.0) => #t)))

    (test-case "14. Ordered-Spine 11-Kernel Catalog & Gap 1A Super32 + mu_C^(2) (RFC-0005 Dim I-A/IV-B)"
      (for-each
        (lambda (L)
          (check (= (length (emit-ordered-spine-fused-quant-tiles-ast L)) 11) => #t)
          (check (= (length (emit-epistemic-super-attn-tiles-ast L)) 6) => #t))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-ordered-spine-fused-quant-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      (check (%sexp-contains-sym? (emit-epistemic-super-attn-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      ;; Gap 1A Audit-Exact sets bit3 (flags=11) + quarter-ULP theta + post-softcap mu_C^(2) shift!
      (dynamic-wind
        (lambda () (set-prefill-audit-exact! #t) (set-prefill-post-softcap-mu2! 0.0))
        (lambda ()
          (let* ((p0 (epistemic-attn-dispatch-plan 16 4 128 0 64 128))
                 (_  (set-prefill-post-softcap-mu2! 1.5))
                 (p1 (epistemic-attn-dispatch-plan 16 4 128 0 64 128)))
            (check (= (list-ref p0 6) 11) => #t)
            (check (= (list-ref p0 7) #x41902CB0) => #t)
            (check (> (list-ref p1 7) (list-ref p0 7)) => #t)))
        (lambda () (set-prefill-audit-exact! #f) (set-prefill-post-softcap-mu2! 0.0))))

    (test-case "15. Low-Rank Bottleneck KEG3 (< 10 MiB) & Live Idempotent Canonical Quotient Verifier (Theorem 19)"
      ;; Low-Rank R=256 (`n_q=2, n_kv=1, hd=128, I_d=512`) is >14x smaller & well below caps!
      (let* ((lr-q4 (eagle-keg3-payload-bytes 2560 512 +eagle-dt-q4-0+ 2 1 128 +eagle-flag-lowrank-bottleneck+))
             (lr-q8 (eagle-keg3-payload-bytes 2560 512 +eagle-dt-q8-0+ 2 1 128 +eagle-flag-lowrank-bottleneck+))
             (lr-kv (eagle-draft-kv-bytes 1 128))
             (lr-ws (eagle-bottleneck-workspace-bytes 2560 512 2 1 128 64 4096)))
        (check (< lr-q4 2000000) => #t)
        (check (< lr-q8 3000000) => #t)
        (check (eagle-budget-admissible? lr-q8 (+ lr-kv 2621440)) => #t)
        (check (< lr-ws (* 200 1048576)) => #t))
      ;; Live BPE Canonical Quotient Verifier: 100% idempotent, fail-closed on non-idempotent raw draft,
      ;; exact KV/transcript identity inside `emmu-kv-commit-greedy-path!`!
      (let* ((pieces '#(" " "  " " tokA" " tokA_eq" " tokB" " tokB_eq" " alpha" " beta"))
             (qs     (make-equivalence-quotient-session 8 '((0 . 1) (2 . 3) (4 . 5)))))
        (check (quotient-verify-table-idempotent? qs) => #t)
        ;; "  " (1) collapses to " " (0); " however" (2) and " but" (3) share canonical rep 2!
        (check (= (quotient-normalize-token qs 1) 0) => #t)
        (check (= (quotient-normalize-token qs 3) 2) => #t)
        ;; Non-idempotent raw draft `3` (`N(3) = 2 != 3`) MUST be rejected fail-closed
        ;; EVEN on exact match `3 == 3` (Theorem 42: closes sibling-collision Byzantine divergence)!
        (check (quotient-admit-token-match! qs 3 2) => #f)
        (check (quotient-admit-token-match! qs 3 3) => #f)
        ;; KL budget gate (`kl-limit-milli = 50`): reject over-budget substitution, admit within budget
        (check (quotient-admit-token-match! qs 2 3 logprob-delta-milli: 80) => #f)
        (check (quotient-admit-token-match! qs 2 3 logprob-delta-milli: 20) => #t)
        ;; Default policy tightens to `'whitespace-punct` (prevents unintended lexical drift)
        (let ((qs-def (make-bpe-quotient-session 8 (lambda (t) (vector-ref pieces t)))))
          (check (eq? (canonical-quotient-session-policy qs-def) 'whitespace-punct) => #t)
          (check (= (quotient-normalize-token qs-def 1) 0) => #t)
          (check (= (quotient-normalize-token qs-def 3) 3) => #t))
        ;; Canonical draft `2` (`N(2) = 2 == N(3)`) is admitted & committed identically to KV & transcript!
        (let* ((st   (make-emmu-kv-tree 64))
               (toks (s32vector 6 2 4))
               (pars (s32vector -1 0 1))
               (pred (s32vector 3 5 7)) ;; target predicts synonym 3 (`~ 2`) & 5 (`~ 4`) then 7!
               (out  (make-s32vector 8 0)))
          (check (emmu-kv-stage-tree! st 0 toks pars 3) => #t)
          (let ((res (emmu-kv-commit-greedy-path! st pred out 3 0
                       (lambda (dt tt) (quotient-admit-token-match! qs dt tt)))))
            ;; Accepted all 3 tokens (vs 1 strict!), emitting EXACT GPU-slot canonical tokens `(2 4 7)`!
            (check (= (emmu-kv-commit-result-n-acc res) 3) => #t)
            (check (= (s32vector-ref out 0) 2) => #t)
            (check (= (s32vector-ref out 1) 4) => #t)
            (check (= (s32vector-ref out 2) 7) => #t)))))

    (test-case "16. Masked MIMO 8x8 & Coherent Ticketed Super-Stages (Theorem 20)"
      (for-each
        (lambda (L)
          (check (= (length (emit-mimo-dark-slot-tiles-ast L)) 4) => #t))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-mimo-dark-slot-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      (let ((cert (certify-ordered-spine-cps-stages gpu-cores: 19 k-resident: 2 launched-tgs: 38)))
        (check (.@ cert admitted?) => #t)
        (check (= (.@ cert extracted-cost) 286) => #t)
        (check (= (.@ cert super-stage-count) 5) => #t)))

    (test-case "17. Single-CB Leaf-Elided EAGLE-3, R=512/k=8192 Budget & Rollout Pool (Theorem 21)"
      (let* ((plan   (.@ EagleBushyProseTopology. compiled-plan))
             ;; Edges `((0 . 0) (0 . 1) (1 . 0) (3 . 0))`: steps 1 & 3 are internal (`#t`), 2 & 4 are leaves (`#f`)!
             (st1    (vector-ref (vector-ref plan 0) 8))
             (st2    (vector-ref (vector-ref plan 1) 8))
             (st3    (vector-ref (vector-ref plan 2) 8))
             (st4    (vector-ref (vector-ref plan 3) 8))
             (r512-q8 (eagle-keg3-payload-bytes 2560 1024 +eagle-dt-q8-0+ 4 1 128 +eagle-flag-lowrank-bottleneck+))
             (r512-kv (eagle-draft-kv-bytes 1 128))
             (r512-ws (eagle-bottleneck-workspace-bytes 2560 1024 4 1 128 64 8192)))
        (check st1 => #t)
        (check st2 => #f)
        (check st3 => #t)
        (check st4 => #f)
        (check (.call EagleEntropyTopologyPolicy. .admit-root-mass? 0.40) => #t)
        (check (.call EagleEntropyTopologyPolicy. .admit-root-mass? 0.12) => #f)
        (check (eagle-budget-admissible? r512-q8 (+ r512-kv 2621440)) => #t)
        (check (< r512-q8 (* 7 1048576)) => #t)
        (check (< r512-ws (* 260 1048576)) => #t)
        ;; Candidate pool assembly from mock 5-step GPU readback
        (let ((rb-t (make-u32vector 20 0))
              (rb-m (make-f32vector 30 0.0)))
          (u32vector-set! rb-t 0 101) (f32vector-set! rb-m 0 0.60)
          (u32vector-set! rb-t 1 102) (f32vector-set! rb-m 1 0.25)
          (u32vector-set! rb-t 4 201) (f32vector-set! rb-m 6 0.70)
          (let ((pool (eagle-build-rollout-pool plan 5 rb-t rb-m)))
            (check (>= (length pool) 3) => #t)
            (check (= (cadr (car pool)) 101) => #t)))))

    (test-case "18. Heterogeneous Multi-Session MIMO Coalescer SWA/Recurrence Safety (Theorem 22)"
      (check (.@ MimoWaveCoalescer. zero-ulp-exact?) => #t)
      (check (= (.@ MimoWaveCoalescer. max-streams) 8) => #t)
      ;; Non-recurrent Gemma-4 SWA (`min-kv-cap = 1024`): `P=24 + K=8 * S=120 = 984 <= 1024` admitted!
      (check (mimo-coalesce-plan-admissible? #f 8 24 120 1024) => #t)
      ;; Non-recurrent `K=16` (`0 B` bank RAM) admitted when `P + 16*S <= min-kv-cap` (`24 + 16*80 = 1304 <= 2048`)!
      (check (mimo-coalesce-plan-admissible? #f 16 24 80 2048) => #t)
      ;; Fail-closed on SWA overflow (`24 + 8 * 130 = 1064 > 1024`), `K=65 > 64`, or unbanked recurrent GDN!
      (check (mimo-coalesce-plan-admissible? #f 8 24 130 1024) => #f)
      (check (mimo-coalesce-plan-admissible? #f 65 24 40 3072) => #f)
      (check (mimo-coalesce-plan-admissible? #t 4 24 120 1024) => #f))

    (test-case "19. Banked-State Hybrid GDN+GQA Multi-Session MIMO 5-Backend Lowering & Bounds (Theorem 23)"
      (for-each
        (lambda (L)
          (check (= (length (emit-banked-gdn-mimo-tiles-ast L)) 2) => #t))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-banked-gdn-mimo-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      ;; Both banked GDN MIMO kernels registered in `emit-graph-batch-core-ast`
      (let* ((all-ast (emit-graph-batch-core-ast))
             (knames  (map (lambda (f) (and (pair? f) (pair? (cdr f)) (cadr f))) all-ast)))
        (check (and (memq 'mg_gdn_conv1d_silu_mimo_b knames) #t) => #t)
        (check (and (memq 'mg_gdn_recurrence_mimo_b knames) #t) => #t))
      ;; Recurrent hybrid GDN model admitted ONLY when `gdn-banked?: #t` & within KV/stream caps!
      (check (mimo-coalesce-plan-admissible? #t 8 24 120 4096 gdn-banked?: #t) => #t)
      (check (mimo-coalesce-plan-admissible? #t 8 24 120 4096 gdn-banked?: #f) => #f)
      (check (mimo-coalesce-plan-admissible? #t 9 24 120 4096 gdn-banked?: #t) => #f)
      ;; OpenJEV-4B (`24` GDN layers, `nv=32, dk=128, n_ch=8192`) `K=8` bank RAM < 512 MiB!
      (check (< (mimo-gdn-bank-bytes 8 24 32 128 8192) +mimo-gdn-max-bank-bytes+) => #t))

    (test-case "20. Unified 256t Parallel GLU, Non-Recurrent K=16 MIMO & Maxwell's Demon Pruner Breaker (Theorems 24-25)"
      ;; 5-backend portable lowering of `Q4GpuTileGluOp` (unified `256t` parallel `Wg`/`Wu` for `bm=8` & `bm=16`)
      (for-each
        (lambda (L)
          (let ((ast (emit-gpu-quant-tiles-ast L)))
            (check (> (length ast) 10) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-gpu-quant-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      ;; Non-recurrent `K=16..64` admitted vs recurrent `K=16/32/64` rejected (`> 512 MiB` UMA cap)
      (check (= +mimo-coalescer-max-streams-non-recurrent+ 64) => #t)
      (check (mimo-coalesce-plan-admissible? #f 16 17 80 2048) => #t)
      (check (mimo-coalesce-plan-admissible? #f 32 17 90 3072) => #t)
      (check (mimo-coalesce-plan-admissible? #f 64 12 47 3072) => #t)
      (check (mimo-coalesce-plan-admissible? #f 64 12 48 3072) => #f)
      (check (mimo-coalesce-plan-admissible? #f 65 12 40 3072) => #f)
      (check (mimo-coalesce-plan-admissible? #t 16 17 80 4096 gdn-banked?: #t) => #f)
      (check (mimo-coalesce-plan-admissible? #t 32 17 80 4096 gdn-banked?: #t) => #f)
      (check (mimo-coalesce-plan-admissible? #t 64 12 47 4096 gdn-banked?: #t) => #f)
      (check (> (mimo-gdn-bank-bytes 16 24 32 128 8192) +mimo-gdn-max-bank-bytes+) => #t)
      ;; Maxwell's Demon Pruner Circuit-Breaker bounds (`trip = 4`, `cooldown = 32`)
      (check (= +exact-lmhead-breaker-trip+ 4) => #t)
      (check (= +exact-lmhead-breaker-cooldown+ 32) => #t))

    (test-case "21. Lean Theorems 26-27: Router-Mass Certified Sparse MoE Margin & Affinity-Union Guards"
      (check (= +moe-sparse-default-k+ 6) => #t)
      ;; Exact certified margin gate (`raw_margin > 2 * C * rho` & `raw_margin >= min_margin`)
      (check (moe-margin-certified? 6.5 8.8 0.30 2.6) => #t)
      (check (moe-margin-certified? 2.4 1.0 0.30 2.6) => #f)
      (check (moe-margin-certified? 3.0 6.0 0.30 2.6) => #f)
      (check (moe-margin-certified? +nan.0 1.0 0.30 2.6) => #f)
      ;; Exact coupon-collector dominance check
      (check (moe-coupon-collector-beats-b1? 10.0 2.0 8 28 3.5) => #t)
      (check (moe-coupon-collector-beats-b1? 10.0 2.0 8 40 2.0) => #f))

    (test-case "22. Lean Theorems 28-29: K<=64 Non-Recurrent MIMO, Queue Report & POO Interface"
      (check (= (.@ MimoWaveCoalescer. max-streams) 8) => #t)
      (check (= (.@ MimoWaveCoalescer. max-streams-non-rec) 64) => #t)
      (check (procedure? (.@ MimoWaveCoalescer. run-queue!)) => #t)
      (let ((qr (make-mimo-queue-report
                  24 8 12 496 4096 140 128 960 16 4 7.8 0.975 4.2
                  6000.0 5800.0 165.5 20.7 0.31 7.6 0 0 (make-vector 24 '()))))
        (check (mimo-queue-report? qr) => #t)
        (check (= (mimo-queue-report-total-requests qr) 24) => #t)
        (check (= (mimo-queue-report-recycled-slots qr) 16) => #t)
        (check (= (mimo-queue-report-trailing-compactions qr) 4) => #t)))

    (test-case "23. Lean Theorem 28: Decode B=48/64 Never Routes Prefill-Only Linear Super32 Attention"
      (let* ((op (make-u32vector 40 0))
             (seen '())
             (next-id 10)
             (read-op (lambda (_idx dst)
                        (do ((k 0 (fx+ k 1))) ((fx>= k 40))
                          (u32vector-set! dst k (u32vector-ref op k)))))
             (resolve (lambda (_slot name _sk _ht _tt _hb _b64)
                        (set! seen (cons name seen))
                        (let ((id next-id)) (set! next-id (fx+ next-id 1)) id)))
             (enc (new-graph-tape-encoder 1 read-op resolve (lambda (_t _n _s) 0) (lambda (ws) (u32vector-fill! ws 0)))))
        ;; Synthetic Op 7 (`GQA_ATTN`): `n_q=16, n_kv=8, hd=256, kv_ring=3072, gated=0, swa=1024, max_blks=0`
        (u32vector-set! op 0 7)
        (u32vector-set! op 1 1) (u32vector-set! op 2 2) (u32vector-set! op 3 3) (u32vector-set! op 4 4)
        (u32vector-set! op 25 16) (u32vector-set! op 26 8) (u32vector-set! op 27 256)
        (u32vector-set! op 28 3072) (u32vector-set! op 29 0) (u32vector-set! op 30 1024) (u32vector-set! op 31 0)
        ;; 1. Decode `run-lm? = #t` at `B = 48` & `B = 64`: MUST route to `mg_gqa_vgrp_d256_b` (`is_tree=1/2` aware)!
        (set! seen '())
        (hash-clear! (graph-tape-encoder-pso-cache enc))
        (graph-tape-encode-range! enc 0 1 48 12 #t 0)
        (check (and (member "mg_gqa_vgrp_d256_b" seen) #t) => #t)
        (check (member "mg_epistemic_super32_attn_d256_b" seen) => #f)
        (set! seen '())
        (hash-clear! (graph-tape-encoder-pso-cache enc))
        (graph-tape-encode-range! enc 0 1 64 12 #t 0)
        (check (and (member "mg_gqa_vgrp_d256_b" seen) #t) => #t)
        (check (member "mg_epistemic_super32_attn_d256_b" seen) => #f)
        ;; 2. Prefill `run-lm? = #f` at `B = 64`: MUST still dispatch `mg_epistemic_super32_attn_d256_b`!
        (set! seen '())
        (hash-clear! (graph-tape-encoder-pso-cache enc))
        (graph-tape-encode-range! enc 0 1 64 0 #f 0)
        (check (and (member "mg_epistemic_super32_attn_d256_b" seen) #t) => #t)))

    (test-case "24. Lean Theorems 30-31: 5-Backend Dual-K BK=128 Q4_0_GPU, 256t Parallel RegGlu & Narrow GDN"
      ;; 1. Verify all 5 GPU backends lower `moe-gdn-decode-tiles` (5 kernels incl. narrow linear & tree GDN)
      ;;    and upgraded Dual-N `BN=64` Shared-`sA` `Q4_0_GPU` tiles with ZERO raw vendor GPU tokens!
      (for-each
        (lambda (L)
          (check (= (length (emit-moe-gdn-decode-tiles-ast L)) 7) => #t))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-moe-gdn-decode-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      (let* ((gdn-ast (emit-moe-gdn-decode-tiles-ast MetalTileLowering.))
             (gnames  (map cadr gdn-ast))
             (q4-ast  (emit-gpu-quant-tiles-ast MetalTileLowering.))
             (qnames  (map cadr q4-ast)))
        (check (and (memq 'mg_gdn_recurrence_narrow_b gnames) #t) => #t)
        (check (and (memq 'mg_gdn_recurrence_tree_narrow_b gnames) #t) => #t)
        (check (and (memq 'mg_qmm_q4gpu_m8 qnames) #t) => #t)
        (check (and (memq 'mg_lmhead_q4gpu_m16 qnames) #t) => #t)
        (check (= (.@ Q4GpuTileLinearOp. bn) 64) => #t)
        (check (= (.@ Q4GpuTileLinearOp. warps) 8) => #t)
        (check (= (.@ Q4GpuTileLmHeadOp. bn) 64) => #t)
        (check (= (.@ Q4GpuRegGluOp. warps) 8) => #t)))

    (test-case "25. Lean Theorem 31: Narrow GDN Linear/Tree Single-Dispatch Routing vs Prefill WY"
      (let* ((op (make-u32vector 40 0))
             (seen '())
             (ro-mode 0)
             (next-id 10)
             (read-op (lambda (_idx dst)
                        (do ((k 0 (fx+ k 1))) ((fx>= k 40))
                          (u32vector-set! dst k (u32vector-ref op k)))))
             (resolve (lambda (_slot name _sk _ht _tt _hb _b64)
                        (set! seen (cons name seen))
                        (let ((id next-id)) (set! next-id (fx+ next-id 1)) id)))
             (enc (new-graph-tape-encoder 1 read-op resolve (lambda (_t _n _s) 0)
                                          (lambda (ws) (u32vector-fill! ws 0) (u32vector-set! ws 1 ro-mode)))))
        ;; Synthetic Op 19 (`GDN_RECURRENCE`): `nk=16, nv=32, dk=128, act=1`
        (u32vector-set! op 0 19)
        (u32vector-set! op 25 16) (u32vector-set! op 26 32) (u32vector-set! op 27 128) (u32vector-set! op 28 1)
        ;; 1. Linear `B = 8, ro = 0`: SINGLE dispatch `mg_gdn_recurrence_narrow_b`, ZERO `mg_gdn_rmsnorm_gate_b`!
        (set! ro-mode 0) (set! seen '()) (hash-clear! (graph-tape-encoder-pso-cache enc))
        (check (= (graph-tape-encode-range! enc 0 1 8 16 #t 0) 1) => #t)
        (check (and (member "mg_gdn_recurrence_narrow_b" seen) #t) => #t)
        (check (member "mg_gdn_rmsnorm_gate_b" seen) => #f)
        ;; 2. Linear `B = 16, ro = 0`: SINGLE dispatch `mg_gdn_recurrence_narrow_b`!
        (set! ro-mode 0) (set! seen '()) (hash-clear! (graph-tape-encoder-pso-cache enc))
        (check (= (graph-tape-encode-range! enc 0 1 16 16 #t 0) 1) => #t)
        (check (and (member "mg_gdn_recurrence_narrow_b" seen) #t) => #t)
        ;; 3. Readonly Tree `B = 8, ro = 2`: SINGLE dispatch `mg_gdn_recurrence_tree_narrow_b`, ZERO `mg_gdn_rmsnorm_gate_b`!
        (set! ro-mode 2) (set! seen '()) (hash-clear! (graph-tape-encoder-pso-cache enc))
        (check (= (graph-tape-encode-range! enc 0 1 8 16 #t 0) 1) => #t)
        (check (and (member "mg_gdn_recurrence_tree_narrow_b" seen) #t) => #t)
        (check (member "mg_gdn_rmsnorm_gate_b" seen) => #f)
        ;; 4. Prefill `B = 32, ro = 0`: MUST still route to WY `mg_gdn_recurrence_b` + `mg_gdn_rmsnorm_gate_b` (`2` dispatches)!
        (set! ro-mode 0) (set! seen '()) (hash-clear! (graph-tape-encoder-pso-cache enc))
        (check (= (graph-tape-encode-range! enc 0 1 32 0 #f 0) 2) => #t)
        (check (and (member "mg_gdn_recurrence_b" seen) #t) => #t)
        (check (and (member "mg_gdn_rmsnorm_gate_b" seen) #t) => #t)))

    (test-case "26. Lean Theorems 32, 35 & 36: 5-Backend Deterministic Split-K, 256t Dual-K Reg m1 & Dual-Proj"
      (for-each
        (lambda (L)
          (check (= (length (emit-split-k-quant-tiles-ast L)) 8) => #t))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-split-k-quant-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      (let* ((ast    (emit-split-k-quant-tiles-ast MetalTileLowering.))
             (knames (map cadr ast)))
        (check (and (memq 'mg_qmm_q4gpu_sk_m8 knames) #t) => #t)
        (check (and (memq 'mg_qmm_q4gpu_sk_m16 knames) #t) => #t)
        (check (and (memq 'mg_splitk_reduce_f32 knames) #t) => #t)
        (check (and (memq 'mg_qmm_q4reg_dk_m1 knames) #t) => #t)
        (check (and (memq 'mg_lmhead_q4reg_dk_m1 knames) #t) => #t)
        (check (and (memq 'mg_qmm_q4gpu_dual_m8 knames) #t) => #t)
        (check (and (memq 'mg_qmm_q4gpu_dual_m16 knames) #t) => #t)
        (check (= (.@ Q4GpuSplitKLinearOp. bn) 64) => #t)
        (check (= (.@ Q4GpuSplitKLinearOp. warps) 8) => #t)
        (check (= (.@ Q4GpuRegDualKLinearOp. warps) 8) => #t)
        (check (= (.@ Q4GpuTileDualProjOp. bn) 64) => #t)
        (check (= (.@ Q4GpuTileDualProjOp. warps) 8) => #t)))

    (test-case "27. Lean Theorems 33-34: 5-Backend DFlash Coalesced FR-Spec, QK-Norm & Entropy Gate"
      (for-each
        (lambda (L)
          (check (= (length (emit-dflash-block-diffusion-tiles-ast L)) 16) => #t))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-contains-sym? (emit-dflash-block-diffusion-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      (let* ((ast    (emit-dflash-block-diffusion-tiles-ast MetalTileLowering.))
             (knames (map cadr ast)))
        (check (and (memq 'mg_dflash_block_seed_b knames) #t) => #t)
        (check (and (memq 'mg_dflash_qk_rmsnorm_b knames) #t) => #t)
        (check (and (memq 'mg_dflash_ctx_concat_b knames) #t) => #t)
        (check (and (memq 'mg_dflash_bidir_attn_b knames) #t) => #t)
        (check (and (memq 'mg_dflash_frspec_blk_q4_0_b knames) #t) => #t)
        (check (and (memq 'mg_dflash_pack_frspec_q4gpu knames) #t) => #t)
        (check (and (memq 'mg_dflash_block_topk_entropy_b knames) #t) => #t))
      ;; Pure-Scheme synthetic `.safetensors` zero-training round-trip
      (let* ((u8  (dflash-build-synthetic-safetensors 64 128 2 1 32 1))
             (idx (safetensors-parse-index u8)))
        (check (safetensors-buffer? u8) => #t)
        (check (safetensors-index? idx) => #t)
        (check (and (safetensors-lookup idx '("fc.weight")) #t) => #t)
        (check (and (safetensors-lookup idx '("layers.0.self_attn.q_proj.weight")) #t) => #t))
      ;; Exact Shannon linear-expectation truncation + Maxwell's Demon guard
      (let ((tau-fn (lambda (B) (cond ((<= B 1) 1.0) ((<= B 4) 1.45) ((<= B 8) 1.95) (else 2.85)))))
        ;; High-confidence prose manifold (p ~ 0.85/slot, 0.9 ms observer, 18.7 ms t1) -> admits multi-token span!
        (let-values (((k-hi el-hi)
                      (dflash-select-entropy-gated-span '#f32(0.90 0.88 0.86 0.85 0.82 0.80 0.78) 7 7 0.9 18.7 tau-fn)))
          (check (>= k-hi 4) => #t)
          (check (> el-hi 3.5) => #t))
        ;; High-surprisal cold prose (p ~ 0.25/slot) -> MUST gate strictly to k=0 (B=1)!
        (let-values (((k-lo _el-lo)
                      (dflash-select-entropy-gated-span '#f32(0.25 0.20 0.15 0.10 0.10 0.10 0.10) 7 7 0.9 18.7 tau-fn)))
          (check (= k-lo 0) => #t))
        ;; Maxwell's Demon heavy observer (obs = 18.0 ms ~ t1) -> MUST throttle to k=0 (B=1)!
        (let-values (((k-obs _el-obs)
                      (dflash-select-entropy-gated-span '#f32(0.75 0.70 0.65 0.60 0.55 0.50 0.45) 7 7 18.0 18.7 tau-fn)))
          (check (= k-obs 0) => #t))))

    (test-case "28. Lean Theorem 33: GGUF-Native MTP SubMsDraftSlotIface Zero-Drift Adapter"
      (let* ((adv-log '())
             (fake-mtp (vector
                         (lambda (cur max-n) (list (+ cur 1) (+ cur 2) (+ cur 3)))
                         (lambda (n-acc last-slot toks)
                           (set! adv-log (cons (list n-acc last-slot toks) adv-log)))))
             (fake-sess (make-vector 16 #f)))
        (vector-set! fake-sess 13 fake-mtp)
        (let ((slot (make-mtp-sub-ms-draft-slot fake-sess))
              (out  (make-s32vector 8 0)))
          (check (SubMsDraftSlotIface? slot) => #t)
          (check (= (SubMsDraftSlotIface-propose-lookahead! slot 41 out 4) 3) => #t)
          (check (list (s32vector-ref out 0) (s32vector-ref out 1) (s32vector-ref out 2)) => '(42 43 44))
          (SubMsDraftSlotIface-observe-commit! slot (s32vector 42 43 44 99) 4)
          (check adv-log => '((4 3 (42 43 44 99)))))))

    (test-case "29. Lean Theorem 34: DFlash Top-2 Probability Tree Dominance & Maxwell Guard"
      (let* ((htoks (u32vector 0 0  10 11  20 21  30 31  40 41  50 51  60 61  70 71))
             ;; Close Top-1/Top-2 split at slot 1 (0.55/0.40) & slot 2 (0.60/0.35): forks beat chain tail!
             (hmeta (f32vector 1.0 0.0 0.0 0.0
                               0.55 0.40 1.2 0.3  0.60 0.35 1.1 0.4  0.55 0.30 1.3 0.3
                               0.50 0.25 1.5 0.2  0.45 0.20 1.7 0.2  0.40 0.15 1.9 0.2  0.35 0.10 2.0 0.2))
             (ot (make-s32vector 8 0)) (op (make-s32vector 8 -1))
             (otc (make-s32vector 8 0)) (opc (make-s32vector 8 -1))
             (tau-fn (lambda (B) (cond ((<= B 1) 1.0) ((<= B 4) 1.45) (else 1.85)))))
        (let-values (((vn-t br-t el-t) (dflash-build-entropy-tree! 9 htoks hmeta 8 ot op 6 0.9 18.8 tau-fn #t #t))
                     ((vn-c br-c el-c) (dflash-build-entropy-tree! 9 htoks hmeta 8 otc opc 6 0.9 18.8 tau-fn #f #t)))
          (check (= vn-t 6) => #t)
          (check (= vn-c 6) => #t)
          (check (> br-t 0) => #t)
          (check (= br-c 0) => #t)
          ;; Tree strictly dominates chain at identical budget B=6!
          (check (> el-t el-c) => #t)
          ;; Valid topological order `parent[0]=-1`, `0 <= parent[i] < i`
          (check (= (s32vector-ref op 0) -1) => #t)
          (do ((i 1 (+ i 1))) ((>= i vn-t))
            (let ((p (s32vector-ref op i)))
              (check (and (>= p 0) (< p i)) => #t))))
        ;; Maxwell's Demon heavy observer (`obs = 10.0 ms > 25% of 18.8 ms`) MUST block to `B=1`!
        (let-values (((vn-b br-b _el-b) (dflash-build-entropy-tree! 9 htoks hmeta 8 ot op 6 10.0 18.8 tau-fn #t #f)))
          (check (= vn-b 1) => #t)
          (check (= br-b 0) => #t))))

    (test-case "30. Lean Theorem 34: HuggingFace model. Prefix + q_norm/k_norm (hd=256) Safetensors"
      (let* ((u8  (dflash-build-synthetic-safetensors 256 512 2 1 256 1 qk-norm?: #t prefix: "model."))
             (idx (safetensors-parse-index u8))
             (qn  (safetensors-lookup idx '("model.layers.0.self_attn.q_norm.weight")))
             (kn  (safetensors-lookup idx '("model.layers.0.self_attn.k_norm.weight"))))
        (check (safetensors-index? idx) => #t)
        (check (and (safetensors-lookup idx '("model.fc.weight")) #t) => #t)
        (check (and qn kn #t) => #t)
        (check (safetensors-tensor-entry-shape qn) => '(256))
        (check (safetensors-tensor-entry-shape kn) => '(256))))))
