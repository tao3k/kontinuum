;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Scheme `gpu-dsl` CST Synthesizer for IDWR `OP_SET_INTERACT_DECIDE`
;;; (`kernel/tile-pipeline/option-interact-ast.ss`, REQ-IDWR-1):
;;;   Synthesizes `kont_msl_idwr_option_interact_decide_0ulp`:
;;;     - Algebraic Linear Projection Fusion:
;;;         z_i = b + <h_i, w_head> + sum_j alpha_{i,j} * <v_j, w_head>
;;;       collapses `v_buf` + `head_w` reads from O(K^2 * D) to O(K * D).
;;;     - Zero-Spill L1-Cached K-Simdgroup Parallel Option-Set Interactor
;;;       (`threadsPerThreadgroup = 32*K`, `2 <= K <= 20`, `<= 640` threads <= 1024;
;;;       `160 B` static threadgroup SRAM, `0 B` persistent KV, `0 B` thread-local
;;;       stack spill; permutation-equivariant unpositioned bidirectional attn).
;;;     - Deterministic canonical simdgroup reduction (`0-ULP` lane-order invariant).
;;;     - Compact `96 B <= 128 B` off-heap writeback (`probs[20]`, `confidence`,
;;;       `chosen_slot`, `num_options`, `flags`; zero vocab logits copy).
;;;
;;; Zero hand-written Metal shaders (`HANDWRITTEN_METAL_SHADERS == 0`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        "./msl-staging-core.ss"
        "./cross-backend-ast.ss")

(export stage-msl-idwr-option-interact-decide-0ulp
        option-interact-bundle-entries)

(def (%idwr-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%idwr-option-interact-body)
  (gpu-dsl-stmts #f
    (tg-array float sh_u 20)
    (tg-array float sh_logits 20)
    (decl uint K (ref meta 0))
    (decl uint D (ref meta 1))
    (decl float head_b (ref head_bias 0))
    (when (or (< K 2) (> K 20) (== D 0)) (return))
    (decl float inv_sqrt_d (/ 1.0 (call sqrt (call float D))))
    (decl float s_sg 0.0)
    ;; Phase A (K simdgroups in parallel, O(D) per simdgroup):
    ;;   Algebraically pre-project s_sg = <h_sg, w_head> and u_sg = <v_sg, w_head>
    ;;   ONCE per option (eliminates O(K^2 * D) v_buf/head_w global loads!).
    (when (< sg K)
      (decl ulong base_sg (* (call ulong sg) (call ulong D)))
      (decl float s_acc 0.0)
      (decl float u_acc 0.0)
      (for (decl uint d lane) (< d D) (+= d 32)
        (decl float hw (ref head_w d))
        (+= s_acc (* (ref opt_h (+ base_sg d)) hw))
        (+= u_acc (* (ref v_buf (+ base_sg d)) hw)))
      (for (decl uint off 16) (> off 0) (set! off (shr off 1))
        (+= s_acc (call simd_shuffle_down s_acc off))
        (+= u_acc (call simd_shuffle_down u_acc off)))
      (set! s_sg (call simd_broadcast s_acc 0))
      (when (== lane 0)
        (set! (ref sh_u sg) u_acc)))
    (tg-barrier)
    ;; Phase B (K simdgroups in parallel, zero-spill L1-cached bidirectional attn):
    ;;   Each simdgroup sg attends across all j in [0..K-1] and contracts alpha_{sg,j} * sh_u[j]
    ;;   purely in registers + 80 B SRAM (ZERO v_buf loads in inner loop, ZERO stack spill!).
    (when (< sg K)
      (decl ulong base_sg (* (call ulong sg) (call ulong D)))
      (array-decl float scores 20)
      (decl float smax -3.402823466e+38)
      (for (decl uint j 0) (< j K) (++ j)
        (decl ulong base_j (* (call ulong j) (call ulong D)))
        (decl float acc 0.0)
        (for (decl uint d lane) (< d D) (+= d 32)
          (+= acc (* (ref q_buf (+ base_sg d)) (ref k_buf (+ base_j d)))))
        (for (decl uint off 16) (> off 0) (set! off (shr off 1))
          (+= acc (call simd_shuffle_down acc off)))
        (set! acc (call simd_broadcast acc 0))
        (decl float sc (* acc inv_sqrt_d))
        (set! (ref scores j) sc)
        (set! smax (call fmax smax sc)))
      (when (== lane 0)
        (decl float denom 0.0)
        (decl float weighted_u 0.0)
        (for (decl uint j 0) (< j K) (++ j)
          (decl float ex (expf (- (ref scores j) smax)))
          (+= denom ex)
          (+= weighted_u (* ex (ref sh_u j))))
        (decl float inv_denom (?: (> denom 0.0) (/ 1.0 denom) (/ 1.0 (call float K))))
        (set! (ref sh_logits sg) (+ (+ head_b s_sg) (* weighted_u inv_denom)))))
    (tg-barrier)
    ;; Phase C (sg == 0, lane == 0):
    ;;   Finalize stable Softmax, normalized entropy confidence, and compact 96 B writeback.
    (when (and (== sg 0) (== lane 0))
      (decl float max_logit -3.402823466e+38)
      (for (decl uint i 0) (< i K) (++ i)
        (set! max_logit (call fmax max_logit (ref sh_logits i))))
      (decl float sum_exp 0.0)
      (array-decl float exps 20)
      (for (decl uint i 0) (< i K) (++ i)
        (decl float ex (expf (- (ref sh_logits i) max_logit)))
        (set! (ref exps i) ex)
        (+= sum_exp ex))
      (decl float inv_sum (?: (> sum_exp 0.0) (/ 1.0 sum_exp) (/ 1.0 (call float K))))
      (decl float entropy 0.0)
      (decl uint best_slot 0)
      (decl float best_p -1.0)
      (for (decl uint i 0) (< i 20) (++ i)
        (if (< i K)
          ((decl float pr (* (ref exps i) inv_sum))
           (set! (ref out_probs i) pr)
           (when (> pr 1.0e-7)
             (set! entropy (- entropy (* pr (call log pr)))))
           (when (> pr best_p)
             (set! best_p pr)
             (set! best_slot i)))
          ((set! (ref out_probs i) 0.0))))
      (decl float max_ent (call log (call float K)))
      (decl float conf (?: (> max_ent 0.0) (- 1.0 (/ entropy max_ent)) 1.0))
      (set! conf (call fmax 0.0 (call fmin 1.0 conf)))
      (set! (ref out_probs 20) conf)
      (set! (ref out_meta 0) best_slot)
      (set! (ref out_meta 1) K)
      (set! (ref out_meta 2) 1))))

(def (stage-msl-idwr-option-interact-decide-0ulp (dim : :fixnum := 256)) => staged-msl-kernel
  (%idwr-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro "idwr_option_interact_decide_0ulp"
      "kont_msl_idwr_option_interact_decide_0ulp" dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        (kernel kont_msl_idwr_option_interact_decide_0ulp
          (((device const float*) opt_h     (buffer 0))
           ((device const float*) q_buf     (buffer 1))
           ((device const float*) k_buf     (buffer 2))
           ((device const float*) v_buf     (buffer 3))
           ((device const float*) head_w    (buffer 4))
           ((device const float*) head_bias (buffer 5))
           ((device const uint*)  meta      (buffer 6))
           ((device float*)       out_probs (buffer 7))
           ((device uint*)        out_meta  (buffer 8))
           (uint lane thread_index_in_simdgroup)
           (uint sg   simdgroup_index_in_threadgroup))
          ,@(%idwr-option-interact-body)))
      #f)))

(def (option-interact-bundle-entries)
  (list (stage-msl-idwr-option-interact-decide-0ulp 256)))
