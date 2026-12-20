;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Contract Verification Suite for Zero-Graph C/FFI Purification +
;;; Four 0-ULP Single-Stream Breakthrough Pillars
;;; (`t/yanxu/Runtime/decode/zero-graph-four-pillars-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call .has?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        :tao3k/kontinuum/std/algorithms/sherman-morrison-rls
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/exact-lmhead-pruning-tiles
                 emit-exact-lmhead-pruning-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
                 emit-zero-shift-hoisted-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/coalesced-lmhead-mma-tiles
                 emit-coalesced-lmhead-mma-tiles-ast)
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/narrow-quant-decode-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-gdn-decode-tiles
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        :tao3k/kontinuum/runtime/epistemic-collapse/mid-layer-compactor
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/runtime/emmu-kv/tree)

(export zero-graph-four-pillars-test)

(def zero-graph-four-pillars-test
  (test-suite "Zero-Graph Blind Device/Tape & Four 0-ULP Single-Stream Pillars"
    (test-case "1. POO AlgorithmContract compliance & canonical formal feature/implementation names"
      (for-each
        (lambda (pair)
          (let ((eng (car pair)) (fname (cadr pair)) (iname (caddr pair)))
            (check (element? AlgorithmContract eng) => #t)
            (check (.@ eng feature-name) => fname)
            (check (.@ eng implementation-name) => iname)
            (check (.@ eng zero-ulp-exact?) => #t)))
        (list
          (list ExactBitplaneLmHeadPruner. 'exact-bitplane-gumbel-lmhead
                'q6k-msb3-cauchy-schwarz-max-stable-gumbel-pruner)
          (list MidLayerDeadBranchCompactor. 'mid-layer-dead-branch-compaction
                'prefix-closed-mid-layer-activation-and-kv-compactor)
          (list LatentMicroPropagatorBase. 'latent-micro-propagator
                'embedding-free-rls-bigram-propagator-with-persistent-actor-overlap))))

    (test-case "2. 5-Backend Portable Tile Lowering for Pillar 1 (16 Q6_K), Zero-Shift (29) & Coalesced LM-Head (4)"
      (for-each
        (lambda (L)
          (check (length (emit-exact-lmhead-pruning-tiles-ast L)) => 16)
          (check (length (emit-zero-shift-hoisted-tiles-ast L)) => 29)
          (check (length (emit-coalesced-lmhead-mma-tiles-ast L)) => 4))
        (all-tile-lowerings))
      (check +q6k-msb3-sb-bytes+ => 128)
      (check +exact-lmhead-max-batch+ => 64))

    (test-case "3. Coupled Murmur3-32 Gumbel noise determinism & T=0 exact zero"
      (check (murmur3-coupled-gumbel-f32 12345 0 2021 0.0) => 0.0)
      (let ((g1 (murmur3-coupled-gumbel-f32 12345 0 2021 0.8))
            (g2 (murmur3-coupled-gumbel-f32 12345 0 2021 0.8))
            (g3 (murmur3-coupled-gumbel-f32 12345 0 2022 0.8)))
        (check (= g1 g2) => #t)
        (check (not (= g1 g3)) => #t)
        (check (flfinite? g1) => #t)))

    (test-case "4. Roofline, Coalescing, Grid-Starvation & Non-Overlapping Batch-Range Calibration"
      (let ((p (active-accelerator-profile)))
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 1 2560 9216 #t #t))
               => "mg_qmm_zshift_q4_0_m1")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 4 4096 2560 #t #t))
               => "mg_qmm_zshift_q4_0_m4")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 8 4096 2560 #t #t))
               => "mg_qmm_cbn_m8_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q4_0 16 8192 2560 #t #t))
               => "mg_qmm_pk_v16_f32_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q8_0 1 64 2048 #t #t))
               => "mg_qmm_narrow_q8_0_m1")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'q5_k 4 4096 2048 #t #t))
               => "mg_qmm_pk_v8_f32_q5_k")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'bf16 1 2048 2048 #t #t))
               => "mg_qmm_spec_bf16_m1")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'linear 'bf16 4 2048 2048 #t #t))
               => "mg_qmm_spec_bf16_m4")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'hyperconnection-down 'q8_0 2 260 8192 #t #t))
               => "mg_hc_down_zshift_q8_0_m2")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'hyperconnection-down 'q8_0 8 260 8192 #t #t))
               => "mg_hc_down_zshift_q8_0_m8")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'hyperconnection-down 'q8_0 16 260 2048 #t #t))
               => "mg_hc_dn_sx_q8_0_m8")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'hyperconnection-up 'q6_k 2 2048 256 #t #t))
               => "mg_hc_up_zshift_q6_k_m2")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'hyperconnection-up 'q6_k 8 2048 256 #t #t))
               => "mg_hc_up_zshift_q6_k_m8")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'gated-linear-unit 'q8_0 1 512 2048 #t #t))
               => "mg_glu_narrow_q8_0_m1")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'gated-linear-unit 'q4_0 16 9216 2560 #t #t))
               => "mg_glu_pk_v16_f32_q4_0")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'lm-head 'q6_k 2 248320 2048 #t #t))
               => "mg_lmhead_zshift_q6_k_m2")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'lm-head 'q6_k 8 262144 2816 #t #t))
               => "mg_lmhead_pk_v8_f16_q6_k")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'lm-head 'q6_k 16 262144 2816 #t #t))
               => "mg_lmhead_pk_v16_f16_q6_k")
        (check (tile-dispatch-plan-pso-name (solve-tile-dispatch-plan p 'lm-head 'q6_k 64 262144 2816 #t #t))
               => "mg_lmhead_camx_m64_q6_k")
        ;; Verify 5-backend portability of narrow-quant & MoE/GDN decode tile modules
        (for-each
          (lambda (L)
            (check (length (emit-narrow-quant-decode-tiles-ast L)) => 18)
            (check (length (emit-moe-gdn-decode-tiles-ast L)) => 7))
          (all-tile-lowerings))))

    (test-case "5. Pillar 2 Mid-Layer Compaction Fail-Closed Survival Validation & Plan Remapping"
      (let ((parents (s32vector -1 0 0 1 1 2 2 5)))
        ;; Valid non-contiguous prefix-closed subtree on GQA/MoE (has-recurrent? = #f)
        (check (validate-compaction-survival-set parents 8 (u32vector 0 2 5 7) #f) => #t)
        (check (survival-set-contiguous-prefix? (u32vector 0 2 5 7)) => #f)
        ;; MUST reject non-contiguous survival on hybrid recurrent GDN (has-recurrent? = #t)!
        (check (validate-compaction-survival-set parents 8 (u32vector 0 2 5 7) #t) => #f)
        ;; Contiguous prefix is valid on BOTH recurrent and non-recurrent!
        (check (validate-compaction-survival-set parents 8 (u32vector 0 1 2 3) #t) => #t)
        (check (survival-set-contiguous-prefix? (u32vector 0 1 2 3)) => #t)
        ;; Adversarial mutants MUST fail closed:
        (check (validate-compaction-survival-set parents 8 (u32vector 0 2 7) #f) => #f)    ;; orphan child 7 (parent 5 dropped)
        (check (validate-compaction-survival-set parents 8 (u32vector 1 3) #f) => #f)      ;; root 0 dropped
        (check (validate-compaction-survival-set parents 8 (u32vector 0 5 2) #f) => #f)    ;; non-monotonic
        ;; Tree plan remapping produces valid 1120-byte EMMU-KV plan
        (let* ((ttree (make-emmu-kv-tree 512))
               (toks  (s32vector 10 20 30 40 50 60 70 80))
               (plan  (build-compacted-tree-plan ttree toks parents 8 (u32vector 0 2 5 7) 16)))
          (check (u8vector-length plan) => 1120))))

    (test-case "6. Pillars 3 & 4 P-Core Latent Micro-Propagator, RLS Learning & Async Overlap"
      (let* ((st (make-latent-propagator-core 32 512 #f))
             (h0 (make-f32vector 128 0.0))
             (h1 (make-f32vector 128 0.0))
             (h2 (make-f32vector 128 0.0)))
        (check (< (latent-propagator-memory-bytes st) (* 4 1024 1024)) => #t)
        (do ((i 0 (+ i 1))) ((= i 128))
          (f32vector-set! h0 i (exact->inexact (sin (* 0.1 (+ i 1)))))
          (f32vector-set! h1 i (exact->inexact (cos (* 0.1 (+ i 1)))))
          (f32vector-set! h2 i (exact->inexact (sin (* 0.2 (+ i 1))))))
        (latent-propagator-reset! st '(10 20 30 40 50 10 20))
        (latent-propagator-observe-verified! st 10 h0 128)
        (latent-propagator-observe-verified! st 20 h1 128)
        (latent-propagator-observe-verified! st 30 h2 128)
        ;; Suffix hit proposes into zero-alloc s32vector buffer
        (let* ((pbuf (make-s32vector 4 0))
               (pn   (latent-propagator-propose-into! st 4 pbuf 0.0 0)))
          (check (> pn 0) => #t))
        ;; Async overlap actor completes cleanly with valid list
        (let* ((hdl (latent-propagator-launch-overlap! st 4 0.0 0))
               (res (latent-propagator-join-overlap! st hdl)))
          (check (list? res) => #t))
        ;; Anisotropy-immune cold-prose gate: low-margin single-count embeddings do NOT spam drafts!
        (latent-propagator-reset! st '(901 902 903))
        (do ((k 0 (+ k 1))) ((= k 20))
          (latent-propagator-observe-verified! st (+ 1000 k) h0 128))
        (check (latent-propagator-propose-into! st 4 (make-s32vector 4 0) 0.0 0) => 0)
        ;; Single-authority POO contract exposes propose-into!, not excised cons-list propose
        (check (.has? LatentMicroPropagatorBase. propose-into!) => #t)
        (check (.has? LatentMicroPropagatorBase. propose) => #f)
        (latent-propagator-close-overlap! st)))))
