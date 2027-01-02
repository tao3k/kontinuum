;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Next-Gen Prefill Architecture:
;;;   - Phase 1: Paired-K Zero-Spill AMX Tile Solver & 5-Backend Portable IR
;;;   - Phase 2: Epistemic Super32 Q-Tiled AMX Attention & Head-Role Split
;;;   - Phase 3: OOPP Pyramidal Compaction, Residual-Convergence Depth-Skip &
;;;              Warmup-Safe Non-Spine Router-Mass Wave Planner (`REQ-EMMU-76/82/83`)

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/paired-k-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/epistemic-super-attn-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/oopp-pyramid-conv-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-gdn-wy
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
        :tao3k/kontinuum/runtime/wavefront/geometric-wave-horizon)

(export oopp-pyramid-conv-pbt-test)

(def (mk-mock-meta mode n-layers H)
  (make-oopp-graph-meta #t mode n-layers H 0 (make-vector n-layers #f) '#()))

(def oopp-pyramid-conv-pbt-test
  (test-suite "next-gen paired-k, epistemic-super32 & oopp-pyramid pbt"

    (test-case "5-backend portable tile lowering for all next-gen IR modules"
      (let ((backends (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
                            AscendTileLowering. VulkanTileLowering.)))
        (for-each
          (lambda (L)
            (check (> (length (emit-paired-k-amx-tiles-ast L)) 10) => #t)
            (check (= (length (emit-epistemic-super-attn-tiles-ast L)) 6) => #t)
            (check (= (length (emit-oopp-pyramid-conv-tiles-ast L)) 9) => #t))
          backends)))

    (test-case "paired-K AMX dispatch obeys K%64 guard and audit/epistemic split"
      (set-prefill-audit-exact! #f)
      (let ((p-epi (spec-qmm-plan 2 256 #t 2560 2560))
            (p-odd (spec-qmm-plan 2 256 #t 2560 2592)))
        (check (and p-epi (string-prefix? "mg_qmm_pk_m64_f16_" (plan-name p-epi))) => #t)
        (check (or (not p-odd) (not (string-prefix? "mg_qmm_pk_" (plan-name p-odd)))) => #t))
      (set-prefill-audit-exact! #t)
      (let ((p-aud (spec-qmm-plan 2 256 #t 2560 2560)))
        (check (and p-aud (string-prefix? "mg_qmm_pk_m64_f32_" (plan-name p-aud))) => #t))
      (set-prefill-audit-exact! #f))

    (test-case "epistemic super32 attention dispatch plan covers D=128/256/512"
      (set-prefill-audit-exact! #f)
      (let ((d128 (epistemic-attn-dispatch-plan 16 4 128 0 64 256))
            (d256 (epistemic-attn-dispatch-plan 16 8 256 1024 0 256))
            (d512 (epistemic-attn-dispatch-plan 16 2 512 0 128 256)))
        (check (car d128) => "mg_epistemic_super32_attn_d128_b")
        (check (car d256) => "mg_epistemic_super32_attn_d256_b")
        (check (car d512) => "mg_epistemic_super32_attn_d512_b")
        (check (cadr d128) => 32)
        (check (cadr d256) => 32)
        (check (cadr d512) => 16)))

    (test-case "protected spine mask unconditionally pins attention sinks, local tail, and wave-end 4"
      (let ((toks (make-s32vector 512 7)))
        ;; Wave 0 of 4096 (bulk wave): sinks [0..63] + wave-end Super32 block [480..511] pinned
        (let-values (((sp ns nt nsp) (build-wave-protected-spine-mask! toks 0 512 4096 #f)))
          (check ns => 64)
          (check nt => 32)
          (do ((i 0 (+ i 1))) ((= i 64))
            (check (u32vector-ref sp i) => 1))
          (do ((i 480 (+ i 1))) ((= i 512))
            (check (u32vector-ref sp i) => 1)))
        ;; Final wave [3072..4095] of 4096: last 256 tokens pinned for lossless code/question tail (25% density)
        (let ((toks1k (make-s32vector 1024 7)))
          (let-values (((sp ns nt nsp) (build-wave-protected-spine-mask! toks1k 3072 1024 4096 #f)))
            (check ns => 0)
            (check nt => 256)
            (do ((i 768 (+ i 1))) ((= i 1024))
              (check (u32vector-ref sp i) => 1))))))

    (test-case "OOPP wave planner monotonicity, floor preservation, and audit-exact flat lock"
      (let* ((meta-py  (mk-mock-meta 'pyramid-moe      30 2816))
             (meta-gdn (mk-mock-meta 'pyramid-gdn-attn 32 2560))
             (pl-aud   (plan-oopp-wave meta-py  1024 64 4 64 #t))
             (pl-py    (plan-oopp-wave meta-py  1024 64 4 64 #f))
             (pl-gdn   (plan-oopp-wave meta-gdn 1024 0 256 0 #f)))
        ;; Audit-Exact MUST lock flat
        (check (oopp-wave-plan-mode pl-aud) => 'flat)
        (check (oopp-wave-plan-compaction-steps pl-aud) => 0)
        (check (oopp-wave-plan-conv-tau-bits pl-aud) => 0)
        ;; Pyramid-MoE monotonic non-increasing, warmup immune, floor >= 256
        (let ((lt (oopp-wave-plan-layer-tokens pl-py))
              (wm (oopp-wave-plan-warmup-layers pl-py))
              (fl (oopp-wave-plan-protected-floor pl-py)))
          (check (>= fl 256) => #t)
          (do ((l 0 (+ l 1))) ((= l wm))
            (check (vector-ref lt l) => 1024))
          (do ((l 1 (+ l 1))) ((= l 30))
            (check (<= (vector-ref lt l) (vector-ref lt (- l 1))) => #t)
            (check (>= (vector-ref lt l) fl) => #t))
          (check (< (vector-ref lt 29) 1024) => #t))
        ;; Pyramid-GDN-Attn preserves 256-token local tail floor and compacts deep layers
        (let ((lt (oopp-wave-plan-layer-tokens pl-gdn)))
          (check (>= (vector-ref lt 31) 256) => #t)
          (check (< (vector-ref lt 31) 1024) => #t))))

    (test-case "super-wave prefill chunk planner supports B=2048, Gemma-4 bulk 938 bps & chunk=16 GDN AST"
      (check (plan-optimal-prefill-chunks 511 512) => '(511))
      (check (plan-optimal-prefill-chunks 4096 1024) => '(1024 1024 1024 1024))
      (check (plan-optimal-prefill-chunks 8192 2048) => '(2048 2048 2048 2048))
      (check (apply + (plan-optimal-prefill-chunks 137)) => 137)
      (check (apply max (plan-optimal-prefill-chunks 137)) => 64)
      ;; Gemma-4 early non-sink bulk wave preserves 3 Super32 blocks (96/1024, 192/2048)
      (let* ((meta-py (mk-mock-meta 'pyramid-moe 30 2816))
             (pl-1k   (plan-oopp-wave meta-py 1024 0 32 64 #f #t #f))
             (pl-2k   (plan-oopp-wave meta-py 2048 0 32 96 #f #t #f)))
        (check (vector-ref (oopp-wave-plan-layer-tokens pl-1k) 29) => 96)
        (check (vector-ref (oopp-wave-plan-layer-tokens pl-2k) 29) => 192))
      ;; Short remainder wave where pinned floor == cb MUST NOT raise CyclicSlot!
      (let* ((meta-gdn (mk-mock-meta 'pyramid-gdn-attn 32 2560))
             (pl-rem   (plan-oopp-wave meta-gdn 160 0 160 0 #f #f #f)))
        (check (vector-ref (oopp-wave-plan-layer-tokens pl-rem) 31) => 160))
      ;; Tail-split keeps bulk waves at B=2048 and caps final tail wave at <= 1024
      (check (oopp-split-tail-chunks '(2048 2047)) => '(2048 1023 1024))
      (check (oopp-split-tail-chunks '(2048 2048 2048 2047)) => '(2048 2048 2048 1023 1024))
      ;; Chunk=16 GDN Recurrence kernel present alongside chunk=8 + rmsnorm_gate
      (let ((asts (emit-hc-ssm-gdn-wy-ast)))
        (check (length asts) => 3)
        (check (cadr (caddr asts)) => 'mg_gdn_recurrence_c16_b)))

    (test-case "Super32 strict 0-ULP directed-affine floor & cumulative mass guard lowers across all 5 backends"
      (letrec ((sexp-has? (lambda (x sym)
                            (cond ((eq? x sym) #t)
                                  ((pair? x) (or (sexp-has? (car x) sym) (sexp-has? (cdr x) sym)))
                                  (else #f)))))
        (for-each
          (lambda (L)
            (let ((asts (emit-epistemic-super-attn-tiles-ast L)))
              (check (= (length asts) 6) => #t)
              (check (sexp-has? asts 'strict_0ulp) => #t)
              (check (sexp-has? asts 'tile_o_min_abs) => #t)
              (check (sexp-has? asts 'ub_safe) => #t)
              (check (sexp-has? asts 'log_rem) => #t)))
          (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
                AscendTileLowering. VulkanTileLowering.)))
      (let ((u (sexpr->c-tree (cons 'msl-unit (emit-epistemic-super-attn-tiles-ast MetalTileLowering.)) #f)))
        (c-tree-validate! u)
        (check (> (string-length (c-tree->string u)) 1000) => #t))
      ;; Audit-exact dispatch enables bit3 (strict_0ulp_annihilate => flags = 11); epistemic keeps flags = 7
      (set-prefill-audit-exact! #t)
      (let ((d-aud (epistemic-attn-dispatch-plan 16 4 128 0 64 256)))
        (check (list-ref d-aud 6) => 11))
      (set-prefill-audit-exact! #f)
      (let ((d-epi (epistemic-attn-dispatch-plan 16 4 128 0 64 256)))
        (check (list-ref d-epi 6) => 7)))))
