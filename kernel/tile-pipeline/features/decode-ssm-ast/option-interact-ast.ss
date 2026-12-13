;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Scheme `gpu-dsl` CST Synthesizer for IDWR `OP_SET_INTERACT_DECIDE`
;;; (`kernel/tile-pipeline/features/decode-ssm-ast/option-interact-ast.ss`, REQ-IDWR-1 / Stage 4):
;;;   Synthesizes `kont_msl_idwr_option_interact_decide_0ulp`:
;;;     - Algebraic Linear Projection Fusion:
;;;         z_i = b + <h_i, w_head> + sum_j alpha_{i,j} * <v_j, w_head>
;;;       collapses `v_buf` + `head_w` reads from O(K^2 * D) to O(K * D).
;;;     - 6.7 KiB Cooperative Exact-FP32 SRAM-Tiled `K`-Simdgroup Kernel:
;;;         * `tg-array float sh_k 1280` (20 x 64 floats = 5,120 B): each simdgroup
;;;           cooperatively loads its own `k_buf[sg]` ONCE per 64-dim tile (-95% `k_buf` reads!)
;;;         * `q0, q1` scalar registers: each lane loads `q_buf[sg]` ONCE per tile
;;;         * `tg-array float sh_scores 400` (20 x 20 floats = 1,600 B): ZERO local
;;;           arrays anywhere in the kernel (`0 B` thread-local stack spill!)
;;;         * Works for arbitrary `D` (64..4096+, including Qwen4-35B-A3B hidden dim)
;;;         * Exact FP32 `~1 ULP` parity (`0 B` persistent KV, `96 B <= 128 B` writeback).
;;;
;;; Zero hand-written Metal shaders (`HANDWRITTEN_METAL_SHADERS == 0`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-idwr-option-interact-decide-0ulp
        stage-msl-idwr-fused-gather-decide-0ulp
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
    (tg-array float sh_scores 400)
    (tg-array float sh_k 1280)
    (decl uint K (ref meta 0))
    (decl uint D (ref meta 1))
    (decl float head_b (ref head_bias 0))
    (when (or (< K 2) (> K 20) (== D 0)) (return))
    (decl float inv_sqrt_d (/ 1.0 (call sqrt (call float D))))
    (decl float s_sg 0.0)
    (decl uint sg_row (* sg 20))
    ;; Phase A (K simdgroups in parallel, O(D)):
    ;;   1. Algebraically pre-project s_sg = <h_sg, w_head> and u_sg = <v_sg, w_head>
    ;;   2. Zero sh_scores[sg, 0..K-1]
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
        (set! (ref sh_u sg) u_acc))
      (when (< lane K)
        (set! (ref sh_scores (+ sg_row lane)) 0.0)))
    (tg-barrier)
    ;; Phase B (Cooperative 64-dim Exact-FP32 SRAM-Tiled Q*K^T):
    ;;   Each simdgroup sg loads ONLY its own k_buf[sg, t..t+63] into sh_k (K* fewer global loads!)
    ;;   and holds q0, q1 in two scalar ALU registers (ZERO stack spill, arbitrary D!).
    (for (decl uint t 0) (< t D) (+= t 64)
      (when (< sg K)
        (decl ulong base_sg (* (call ulong sg) (call ulong D)))
        (decl uint d0 (+ t lane))
        (decl uint d1 (+ d0 32))
        (decl uint sk_base (* sg 64))
        (set! (ref sh_k (+ sk_base lane))
              (?: (< d0 D) (ref k_buf (+ base_sg d0)) 0.0))
        (set! (ref sh_k (+ sk_base (+ lane 32)))
              (?: (< d1 D) (ref k_buf (+ base_sg d1)) 0.0)))
      (tg-barrier)
      (when (< sg K)
        (decl ulong base_sg (* (call ulong sg) (call ulong D)))
        (decl uint d0 (+ t lane))
        (decl uint d1 (+ d0 32))
        (decl float q0 (?: (< d0 D) (ref q_buf (+ base_sg d0)) 0.0))
        (decl float q1 (?: (< d1 D) (ref q_buf (+ base_sg d1)) 0.0))
        (for (decl uint j 0) (< j K) (++ j)
          (decl uint kj_base (* j 64))
          (decl float acc (+ (* q0 (ref sh_k (+ kj_base lane)))
                             (* q1 (ref sh_k (+ kj_base (+ lane 32))))))
          (for (decl uint off 16) (> off 0) (set! off (shr off 1))
            (+= acc (call simd_shuffle_down acc off)))
          (when (== lane 0)
            (+= (ref sh_scores (+ sg_row j)) acc))))
      (tg-barrier))
    ;; Phase B2 (lane 0 per simdgroup, O(K) in SRAM): Softmax attention & sh_u contraction
    (when (and (< sg K) (== lane 0))
      (decl float smax -3.402823466e+38)
      (for (decl uint j 0) (< j K) (++ j)
        (decl float sc (* (ref sh_scores (+ sg_row j)) inv_sqrt_d))
        (set! (ref sh_scores (+ sg_row j)) sc)
        (set! smax (call fmax smax sc)))
      (decl float denom 0.0)
      (decl float weighted_u 0.0)
      (for (decl uint j 0) (< j K) (++ j)
        (decl float ex (expf (- (ref sh_scores (+ sg_row j)) smax)))
        (+= denom ex)
        (+= weighted_u (* ex (ref sh_u j))))
      (decl float inv_denom (?: (> denom 0.0) (/ 1.0 denom) (/ 1.0 (call float K))))
      (set! (ref sh_logits sg) (+ (+ head_b s_sg) (* weighted_u inv_denom))))
    (tg-barrier)
    ;; Phase C (sg == 0, lane == 0, ZERO local arrays):
    ;;   Finalize stable Softmax, normalized entropy confidence, and compact 96 B writeback.
    (when (and (== sg 0) (== lane 0))
      (decl float max_logit -3.402823466e+38)
      (for (decl uint i 0) (< i K) (++ i)
        (set! max_logit (call fmax max_logit (ref sh_logits i))))
      (decl float sum_exp 0.0)
      (for (decl uint i 0) (< i K) (++ i)
        (decl float ex (expf (- (ref sh_logits i) max_logit)))
        (set! (ref sh_logits i) ex)
        (+= sum_exp ex))
      (decl float inv_sum (?: (> sum_exp 0.0) (/ 1.0 sum_exp) (/ 1.0 (call float K))))
      (decl float entropy 0.0)
      (decl uint best_slot 0)
      (decl float best_p -1.0)
      (for (decl uint i 0) (< i 20) (++ i)
        (if (< i K)
          ((decl float pr (* (ref sh_logits i) inv_sum))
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

(def (%idwr-fused-gather-wv-fold-body)
  (gpu-dsl-stmts #f
    (tg-array float sh_u 20)
    (tg-array float sh_logits 20)
    (tg-array float sh_scores 400)
    (tg-array float sh_k 1280)
    (decl uint K (ref meta 0))
    (decl uint D (ref meta 1))
    (decl uint R (ref meta 2))
    (decl uint B (ref meta 3))
    (decl float head_b (ref head_bias 0))
    (when (or (< K 2) (> K 20) (== D 0) (== R 0) (> R 256) (< B K)) (return))
    (decl float inv_sqrt_r (/ 1.0 (call sqrt (call float R))))
    (decl float s_sg 0.0)
    (decl uint sg_row (* sg 20))
    (decl uint trow 0)
    (when (< sg K)
      (set! trow (ref terminal_nodes sg))
      (when (>= trow B) (set! trow 0)))
    ;; Phase A (K simdgroups in parallel, direct zero-copy gather from live buf_X):
    ;;   Computes BOTH s_sg = <buf_X[trow], head_w> AND u_sg = <buf_X[trow], wv_eff>
    ;;   in ONE pass (100% eliminates W_v GEMM & v_buf DRAM via W_v^T * w_head fold!).
    (when (< sg K)
      (decl ulong base_x (* (call ulong trow) (call ulong D)))
      (decl float s_acc 0.0)
      (decl float u_acc 0.0)
      (for (decl uint d lane) (< d D) (+= d 32)
        (decl float xv (ref buf_x (+ base_x d)))
        (+= s_acc (* xv (ref head_w d)))
        (+= u_acc (* xv (ref wv_eff d))))
      (for (decl uint off 16) (> off 0) (set! off (shr off 1))
        (+= s_acc (call simd_shuffle_down s_acc off))
        (+= u_acc (call simd_shuffle_down u_acc off)))
      (set! s_sg (call simd_broadcast s_acc 0))
      (when (== lane 0)
        (set! (ref sh_u sg) u_acc))
      (when (< lane K)
        (set! (ref sh_scores (+ sg_row lane)) 0.0)))
    (tg-barrier)
    ;; Phase B (Zero-DRAM-intermediate fused Q/K projection into 5 KiB sh_k SRAM):
    ;;   W_qT and W_kT have coalesced [D, R] layout; buf_X[trow, d] broadcasts uniformly
    ;;   across all 32 lanes while lanes read 32 contiguous columns r0, r1!
    (for (decl uint t 0) (< t R) (+= t 64)
      (decl float q0 0.0)
      (decl float q1 0.0)
      (when (< sg K)
        (decl ulong base_x (* (call ulong trow) (call ulong D)))
        (decl uint r0 (+ t lane))
        (decl uint r1 (+ r0 32))
        (decl float k0 0.0)
        (decl float k1 0.0)
        (for (decl uint d 0) (< d D) (++ d)
          (decl float xv (ref buf_x (+ base_x d)))
          (decl ulong w_row (* (call ulong d) (call ulong R)))
          (when (< r0 R)
            (+= q0 (* xv (ref wqt (+ w_row r0))))
            (+= k0 (* xv (ref wkt (+ w_row r0)))))
          (when (< r1 R)
            (+= q1 (* xv (ref wqt (+ w_row r1))))
            (+= k1 (* xv (ref wkt (+ w_row r1))))))
        (decl uint sk_base (* sg 64))
        (set! (ref sh_k (+ sk_base lane)) k0)
        (set! (ref sh_k (+ sk_base (+ lane 32))) k1))
      (tg-barrier)
      (when (< sg K)
        (for (decl uint j 0) (< j K) (++ j)
          (decl uint kj_base (* j 64))
          (decl float acc (+ (* q0 (ref sh_k (+ kj_base lane)))
                             (* q1 (ref sh_k (+ kj_base (+ lane 32))))))
          (for (decl uint off 16) (> off 0) (set! off (shr off 1))
            (+= acc (call simd_shuffle_down acc off)))
          (when (== lane 0)
            (+= (ref sh_scores (+ sg_row j)) acc))))
      (tg-barrier))
    ;; Phase B2 (lane 0 per simdgroup, O(K) in SRAM): Softmax attention & sh_u contraction
    (when (and (< sg K) (== lane 0))
      (decl float smax -3.402823466e+38)
      (for (decl uint j 0) (< j K) (++ j)
        (decl float sc (* (ref sh_scores (+ sg_row j)) inv_sqrt_r))
        (set! (ref sh_scores (+ sg_row j)) sc)
        (set! smax (call fmax smax sc)))
      (decl float denom 0.0)
      (decl float weighted_u 0.0)
      (for (decl uint j 0) (< j K) (++ j)
        (decl float ex (expf (- (ref sh_scores (+ sg_row j)) smax)))
        (+= denom ex)
        (+= weighted_u (* ex (ref sh_u j))))
      (decl float inv_denom (?: (> denom 0.0) (/ 1.0 denom) (/ 1.0 (call float K))))
      (set! (ref sh_logits sg) (+ (+ head_b s_sg) (* weighted_u inv_denom))))
    (tg-barrier)
    ;; Phase C (sg == 0, lane == 0, ZERO local arrays): compact 96 B writeback
    (when (and (== sg 0) (== lane 0))
      (decl float max_logit -3.402823466e+38)
      (for (decl uint i 0) (< i K) (++ i)
        (set! max_logit (call fmax max_logit (ref sh_logits i))))
      (decl float sum_exp 0.0)
      (for (decl uint i 0) (< i K) (++ i)
        (decl float ex (expf (- (ref sh_logits i) max_logit)))
        (set! (ref sh_logits i) ex)
        (+= sum_exp ex))
      (decl float inv_sum (?: (> sum_exp 0.0) (/ 1.0 sum_exp) (/ 1.0 (call float K))))
      (decl float entropy 0.0)
      (decl uint best_slot 0)
      (decl float best_p -1.0)
      (for (decl uint i 0) (< i 20) (++ i)
        (if (< i K)
          ((decl float pr (* (ref sh_logits i) inv_sum))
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

(def (stage-msl-idwr-fused-gather-decide-0ulp (dim : :fixnum := 256)) => staged-msl-kernel
  (%idwr-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro "idwr_fused_gather_decide_0ulp"
      "kont_msl_idwr_fused_gather_decide_0ulp" dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        (kernel kont_msl_idwr_fused_gather_decide_0ulp
          (((device const float*) buf_x          (buffer 0))
           ((device const uint*)  terminal_nodes (buffer 1))
           ((device const float*) wqt            (buffer 2))
           ((device const float*) wkt            (buffer 3))
           ((device const float*) head_w         (buffer 4))
           ((device const float*) wv_eff         (buffer 5))
           ((device const float*) head_bias      (buffer 6))
           ((device const uint*)  meta           (buffer 7))
           ((device float*)       out_probs      (buffer 8))
           ((device uint*)        out_meta       (buffer 9))
           (uint lane thread_index_in_simdgroup)
           (uint sg   simdgroup_index_in_threadgroup))
          ,@(%idwr-fused-gather-wv-fold-body)))
      #f)))

(def (option-interact-bundle-entries)
  (list (stage-msl-idwr-option-interact-decide-0ulp 256)
        (stage-msl-idwr-fused-gather-decide-0ulp 256)))
