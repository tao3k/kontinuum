;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Pure-Scheme GPU-Graph 1-Layer EAGLE-3 Self-Distillation
;;; Forward, Analytic Backward, Frozen-Target KL/CE Logit Distillation, and Fused
;;; AdamW Micro-Kernels (`kernel/tile-pipeline/graph-ast/eagle-distill-tiles.ss`,
;;; ADR-0246 Section 5: Vertical-Domain & Cold-Prose Pure-Scheme Self-Distiller).
;;;
;;; Architectural Guarantees:
;;;   - ZERO Python/PyTorch/MLX, ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`.
;;;   - Pure FP32 32x32x16 register-blocked (4x4/thread) tiled GEMMs (`NT`/`NN`/`TN`)
;;;     deliver deterministic exact gradients with zero FP16 underflow across
;;;     Metal, CUDA, ROCm, Ascend CANN, and Vulkan Compute.
;;;   - Exact FlashAttention-style causal GQA + NeoX RoPE forward/backward with
;;;     zero O(T^2) global memory and zero floating-point atomics.
;;;   - Zero-copy frozen-target quantized `W_lm` (`Q4_0`/`Q8_0`/`Q6_K`/`F32`)
;;;     shortlist gather enables exact analytic KL-divergence distillation back
;;;     into the 1-Layer EAGLE-3 draft head without duplicating target weights.

(import (only-in :clan/poo/object .def .@ .cc)
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering
        :tao3k/kontinuum/kernel/tile-pipeline/tile-op-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/tile-op-prototypes)

(export
  DistillGemmOp.
  DistillRmsNormFwdOp.
  DistillRmsNormBwdOp.
  DistillElemOp.
  DistillRopeQkvOp.
  DistillGqaAttnFwdOp.
  DistillGqaAttnBwdDqOp.
  DistillGqaAttnBwdDkvOp.
  DistillSwiGluFwdOp.
  DistillSwiGluBwdOp.
  DistillGatherWlmF32Op.
  DistillKlLossGradOp.
  DistillAdamWOp.
  +eagle-distill-op-catalog+
  emit-eagle-distill-tiles-ast)

(def (%dsym . parts)
  (string->symbol
    (apply string-append
      (map (lambda (p) (if (number? p) (number->string p) (if (symbol? p) (symbol->string p) p))) parts))))

;; ---------------------------------------------------------------------------
;; 1. Pure-FP32 32x32x16 Register-Blocked (4x4/thread, 64t) Tiled GEMMs
;;    `nt`: Y[M,N] = A[M,K] @ B[N,K]^T
;;    `nn`: Y[M,N] = A[M,K] @ B[K,N]
;;    `tn`: Y[M,N] = A[K,M]^T @ B[K,N]
;; ---------------------------------------------------------------------------

(.def (DistillGemmOp. self [TileOpBase.])
  op-family: 'eagle-distill-gemm
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'fp32-register-blocked-tiled-gemm
  op-kind: 'distill-gemm dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill_gemm"
  gemm-mode: 'nt
  bm: 32 bn: 32 bk: 16 bank-pad: 1 warps: 2 min-batch: 1 max-batch: 256
  sram-bytes: 4352 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_distill_gemm_" (symbol->string (.@ self gemm-mode)))
  .emit-ast:
    (lambda (L)
      (let* ((mode (.@ self gemm-mode))
             (nm   (string->symbol (.@ self pso-name)))
             (r4   '(0 1 2 3))
             (load-a
               (if (eq? mode 'tn)
                 `(?: (and (< (+ k0 lk) K) (< (+ bm lr) M))
                      (ref A (+ (* (call ulong (+ k0 lk)) (call ulong M)) (call ulong (+ bm lr))))
                      (f 0.0))
                 `(?: (and (< (+ bm lr) M) (< (+ k0 lk) K))
                      (ref A (+ (* (call ulong (+ bm lr)) (call ulong K)) (call ulong (+ k0 lk))))
                      (f 0.0))))
             (load-b
               (if (eq? mode 'nt)
                 `(?: (and (< (+ bn lr) N) (< (+ k0 lk) K))
                      (ref B (+ (* (call ulong (+ bn lr)) (call ulong K)) (call ulong (+ k0 lk))))
                      (f 0.0))
                 `(?: (and (< (+ k0 lk) K) (< (+ bn lr) N))
                      (ref B (+ (* (call ulong (+ k0 lk)) (call ulong N)) (call ulong (+ bn lr))))
                      (f 0.0)))))
        (tile-kernel-2d-tid L nm
          ((ro float A 0) (ro float B 1) (rw float Y 2)
           (const uint M 3) (const uint N 4) (const uint K 5) (const uint add_y 6))
          (decl uint bn (* (gid-x) (u 32)))
          (decl uint bm (* (gid-y) (u 32)))
          (if (or (>= bn N) (>= bm M)) ((return)))
          (local-array float sA 544)
          (local-array float sB 544)
          (decl uint tx (bit-and tid (u 7)))
          (decl uint ty (shr tid (u 3)))
          (decl uint r0 (shl ty (u 2)))
          (decl uint c0 (shl tx (u 2)))
          (for-unroll (ri r4)
            (for-unroll (ci r4)
              (decl float ,(%dsym "c" ri "_" ci) (f 0.0))))
          (for (decl uint k0 (u 0)) (< k0 K) (+= k0 (u 16))
            (for-unroll (p '(0 1 2 3 4 5 6 7))
              (scope
                (decl uint idx (+ tid (u ,(* p 64))))
                (decl uint lr  (shr idx (u 4)))
                (decl uint lk  (bit-and idx (u 15)))
                (decl uint sidx (+ (* lr (u 17)) lk))
                (set! (ref sA sidx) ,load-a)
                (set! (ref sB sidx) ,load-b)))
            (barrier)
            (for (decl uint kk (u 0)) (< kk (u 16)) (++ kk)
              (for-unroll (ri r4)
                (decl float ,(%dsym "av" ri) (ref sA (+ (* (+ r0 (u ,ri)) (u 17)) kk))))
              (for-unroll (ci r4)
                (decl float ,(%dsym "bv" ci) (ref sB (+ (* (+ c0 (u ,ci)) (u 17)) kk))))
              (for-unroll (ri r4)
                (for-unroll (ci r4)
                  (+= ,(%dsym "c" ri "_" ci) (* ,(%dsym "av" ri) ,(%dsym "bv" ci))))))
            (barrier))
          (for-unroll (ri r4)
            (if (< (+ bm (+ r0 (u ,ri))) M)
              ((decl ulong row_off (* (call ulong (+ bm (+ r0 (u ,ri)))) (call ulong N)))
               (for-unroll (ci r4)
                 (if (< (+ bn (+ c0 (u ,ci))) N)
                   ((decl ulong yi (+ row_off (call ulong (+ bn (+ c0 (u ,ci))))))
                    (decl float vv ,(%dsym "c" ri "_" ci))
                    (set! (ref Y yi) (?: (!= add_y (u 0)) (+ (ref Y yi) vv) vv))))))))))))

;; ---------------------------------------------------------------------------
;; 2. Batched Strided RMSNorm Forward & Analytic Backward
;;    Handles weighted RMSNorm (`has_w=1`) and unweighted per-slice concat
;;    (`has_w=0`, arbitrary `out_stride`/`out_off` into `[T, 2H]` or `[T, 3H]`).
;; ---------------------------------------------------------------------------

(.def (DistillRmsNormFwdOp. self [TileOpBase.])
  op-family: 'eagle-distill-norm
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'batched-strided-rmsnorm-forward
  op-kind: 'distill-norm dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 256
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_rmsnorm_fwd"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_distill_rmsnorm_fwd
        ((ro float X 0) (ro float W 1) (rw float Y 2) (rw float r_out 3)
         (const uint T 4) (const uint H 5) (const uint out_stride 6) (const uint out_off 7)
         (const float eps 8) (const uint has_w 9))
        (local-array float s0 8)
        (decl uint t (gid-1d))
        (if (>= t T) ((return)))
        (decl ulong x_base (* (call ulong t) (call ulong H)))
        (decl ulong y_base (+ (* (call ulong t) (call ulong out_stride)) (call ulong out_off)))
        (decl float acc (f 0.0))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v (ref X (+ x_base (call ulong i))))
          (+= acc (* v v)))
        (set! acc (warp-sum acc))
        (if (== lane (u 0)) ((set! (ref s0 sg) acc)))
        (barrier)
        (if (== tid (u 0))
          ((decl float tot (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= tot (ref s0 w)))
           (decl float r (call rsqrt (+ (/ tot (call float H)) eps)))
           (set! (ref s0 (int 0)) r)
           (set! (ref r_out t) r)))
        (barrier)
        (decl float r (ref s0 (int 0)))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v (* (ref X (+ x_base (call ulong i))) r))
          (if (!= has_w (u 0)) ((set! v (* v (ref W i)))))
          (set! (ref Y (+ y_base (call ulong i))) v)))))

(.def (DistillRmsNormBwdOp. self [TileOpBase.])
  op-family: 'eagle-distill-norm
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'batched-strided-rmsnorm-backward
  op-kind: 'distill-norm dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 256
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_rmsnorm_bwd"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_distill_rmsnorm_bwd
        ((ro float X 0) (ro float W 1) (ro float dY 2) (ro float r_in 3)
         (rw float dX 4) (rw float dW_rows 5)
         (const uint T 6) (const uint H 7) (const uint dy_stride 8) (const uint dy_off 9)
         (const uint has_w 10) (const uint add_dx 11))
        (local-array float s0 8)
        (decl uint t (gid-1d))
        (if (>= t T) ((return)))
        (decl ulong x_base  (* (call ulong t) (call ulong H)))
        (decl ulong dy_base (+ (* (call ulong t) (call ulong dy_stride)) (call ulong dy_off)))
        (decl float r (ref r_in t))
        (decl float dot_gx (f 0.0))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float xv (ref X (+ x_base (call ulong i))))
          (decl float gv (ref dY (+ dy_base (call ulong i))))
          (if (!= has_w (u 0))
            ((set! (ref dW_rows (+ x_base (call ulong i))) (* gv (* xv r)))
             (set! gv (* gv (ref W i)))))
          (+= dot_gx (* gv xv)))
        (set! dot_gx (warp-sum dot_gx))
        (if (== lane (u 0)) ((set! (ref s0 sg) dot_gx)))
        (barrier)
        (if (== tid (u 0))
          ((decl float tot (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= tot (ref s0 w)))
           (set! (ref s0 (int 0)) (/ (* tot (* r r)) (call float H)))))
        (barrier)
        (decl float c (ref s0 (int 0)))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float xv (ref X (+ x_base (call ulong i))))
          (decl float gv (ref dY (+ dy_base (call ulong i))))
          (if (!= has_w (u 0)) ((set! gv (* gv (ref W i)))))
          (decl float dxv (* r (- gv (* c xv))))
          (decl ulong oi (+ x_base (call ulong i)))
          (set! (ref dX oi) (?: (!= add_dx (u 0)) (+ (ref dX oi) dxv) dxv))))))

;; ---------------------------------------------------------------------------
;; 3. Elementwise Residual / Col-Sum / Feature-MSE Helper (`mg_distill_elem_op`)
;;    mode 0: dst[i] = a[i] + b[i]
;;    mode 1: dst[i] += a[i]
;;    mode 2: dst[i] += sum_{t=0..T-1} a[t*N + i]  (deterministic dW_norm reduce!)
;;    mode 3: dst[i] += scale * clamp(a[i] - b[i], -1, 1) (Smooth-L1 feature grad!)
;;    mode 4: dst[i] = a[i]
;; ---------------------------------------------------------------------------

(.def (DistillElemOp. self [TileOpBase.])
  op-family: 'eagle-distill-elem
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'elementwise-residual-colsum-feature-grad
  op-kind: 'distill-elem dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 256
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_elem_op"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_distill_elem_op
        ((ro float A 0) (ro float B 1) (rw float dst 2)
         (const uint N 3) (const uint T 4) (const uint mode 5) (const float scale 6))
        (decl uint i (+ (* (gid-1d) (u 256)) tid))
        (if (>= i N) ((return)))
        (if (== mode (u 0))
          ((set! (ref dst i) (+ (ref A i) (ref B i))))
          ((if (== mode (u 1))
             ((+= (ref dst i) (ref A i)))
             ((if (== mode (u 2))
                ((decl float acc (f 0.0))
                 (for (decl uint t (u 0)) (< t T) (++ t)
                   (+= acc (ref A (+ (* (call ulong t) (call ulong N)) (call ulong i)))))
                 (+= (ref dst i) acc))
                ((if (== mode (u 3))
                   ((decl float diff (- (ref A i) (ref B i)))
                    (decl float g (call clamp diff (neg (f 1.0)) (f 1.0)))
                    (+= (ref dst i) (* scale g)))
                   ((set! (ref dst i) (ref A i)))))))))))))

;; ---------------------------------------------------------------------------
;; 4. Batched NeoX RoPE Forward & Inverse (`mg_distill_rope_qkv`)
;;    Applies RoPE (`inv_sign = +1.0` fwd, `-1.0` bwd) to Q and K inside
;;    packed `QKV[T, qkv_dim]` (`n_q + n_kv` TGs x `T` grid, `128t`).
;; ---------------------------------------------------------------------------

(.def (DistillRopeQkvOp. self [TileOpBase.])
  op-family: 'eagle-distill-attn
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'batched-neox-rope-fwd-bwd
  op-kind: 'distill-rope dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 256
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_rope_qkv"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_distill_rope_qkv
        ((rw float qkv 0)
         (const uint T 1) (const uint n_q 2) (const uint n_kv 3) (const uint hd 4)
         (const uint pos_base 5) (const float rope_theta 6) (const float inv_sign 7))
        (decl uint h (gid-x))
        (decl uint t (gid-y))
        (decl uint half_hd (shr hd (u 1)))
        (if (or (>= h (+ n_q n_kv)) (>= t T) (>= tid half_hd)) ((return)))
        (decl uint q_dim (* n_q hd))
        (decl uint kv_dim (* n_kv hd))
        (decl uint qkv_dim (+ q_dim (* (u 2) kv_dim)))
        (decl ulong row_off (* (call ulong t) (call ulong qkv_dim)))
        (decl ulong h_off (?: (< h n_q)
                              (* (call ulong h) (call ulong hd))
                              (+ (call ulong q_dim) (* (call ulong (- h n_q)) (call ulong hd)))))
        (decl float freq (/ (f 1.0) (call pow rope_theta (/ (call float (shl tid (u 1))) (call float hd)))))
        (decl float ang (* (call float (+ pos_base t)) freq))
        (decl float cs (call cos ang))
        (decl float sn (* inv_sign (call sin ang)))
        (decl ulong i0 (+ (+ row_off h_off) (call ulong tid)))
        (decl ulong i1 (+ i0 (call ulong half_hd)))
        (decl float x0 (ref qkv i0))
        (decl float x1 (ref qkv i1))
        (set! (ref qkv i0) (- (* x0 cs) (* x1 sn)))
        (set! (ref qkv i1) (+ (* x0 sn) (* x1 cs))))))

;; ---------------------------------------------------------------------------
;; 5. Exact Causal GQA Self-Attention Forward & Zero-Atomic Flash Backward
;; ---------------------------------------------------------------------------

(.def (DistillGqaAttnFwdOp. self [TileOpBase.])
  op-family: 'eagle-distill-attn
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'batched-causal-gqa-online-softmax-fwd
  op-kind: 'distill-attn dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 256
  sram-bytes: 16 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_gqa_attn_fwd"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_distill_gqa_attn_fwd
        ((ro float qkv 0) (rw float attn_out 1) (rw float lse_out 2)
         (const uint T 3) (const uint n_q 4) (const uint n_kv 5) (const uint hd 6))
        (local-array float sRed 4)
        (if (< tid (u 4)) ((set! (ref sRed tid) (f 0.0))))
        (barrier)
        (decl uint hq (gid-x))
        (decl uint t  (gid-y))
        (if (or (>= hq n_q) (>= t T) (>= tid hd)) ((return)))
        (decl uint gqa_r (/ n_q n_kv))
        (decl uint hkv (/ hq gqa_r))
        (decl uint q_dim (* n_q hd))
        (decl uint kv_dim (* n_kv hd))
        (decl uint qkv_dim (+ q_dim (* (u 2) kv_dim)))
        (decl ulong q_off (+ (* (call ulong t) (call ulong qkv_dim)) (call ulong (+ (* hq hd) tid))))
        (decl float q_d (ref qkv q_off))
        (decl float scale (call rsqrt (call float hd)))
        (decl float m_run (neg (f 1e+30)))
        (decl float l_run (f 0.0))
        (decl float acc (f 0.0))
        (decl uint k_sub (+ q_dim (+ (* hkv hd) tid)))
        (decl uint v_sub (+ (+ q_dim kv_dim) (+ (* hkv hd) tid)))
        (for (decl uint s (u 0)) (<= s t) (++ s)
          (decl ulong sb (* (call ulong s) (call ulong qkv_dim)))
          (decl float kd (ref qkv (+ sb (call ulong k_sub))))
          (decl float vd (ref qkv (+ sb (call ulong v_sub))))
          (decl float pr (warp-sum (* q_d kd)))
          (if (== lane (u 0)) ((set! (ref sRed sg) pr)))
          (barrier)
          (decl float sc (* (+ (+ (ref sRed (int 0)) (ref sRed (int 1)))
                               (+ (ref sRed (int 2)) (ref sRed (int 3)))) scale))
          (barrier)
          (decl float m_new (call max m_run sc))
          (decl float alpha (call exp (- m_run m_new)))
          (decl float beta  (call exp (- sc m_new)))
          (set! acc (+ (* acc alpha) (* beta vd)))
          (set! l_run (+ (* l_run alpha) beta))
          (set! m_run m_new))
        (decl ulong o_off (+ (* (call ulong t) (call ulong q_dim)) (call ulong (+ (* hq hd) tid))))
        (set! (ref attn_out o_off) (/ acc (call max l_run (f 1e-12))))
        (if (== tid (u 0))
          ((set! (ref lse_out (+ (* t n_q) hq)) (+ m_run (call log (call max l_run (f 1e-12))))))))))

(.def (DistillGqaAttnBwdDqOp. self [TileOpBase.])
  op-family: 'eagle-distill-attn
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'batched-causal-gqa-flash-bwd-dq
  op-kind: 'distill-attn dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 256
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_gqa_bwd_dq"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_distill_gqa_bwd_dq
        ((ro float qkv 0) (ro float attn_out 1) (ro float d_attn 2) (ro float lse_in 3)
         (rw float d_qkv 4) (rw float d_dot_out 5)
         (const uint T 6) (const uint n_q 7) (const uint n_kv 8) (const uint hd 9))
        (local-array float sR0 4)
        (local-array float sR1 4)
        (if (< tid (u 4)) ((set! (ref sR0 tid) (f 0.0)) (set! (ref sR1 tid) (f 0.0))))
        (barrier)
        (decl uint hq (gid-x))
        (decl uint t  (gid-y))
        (if (or (>= hq n_q) (>= t T) (>= tid hd)) ((return)))
        (decl uint gqa_r (/ n_q n_kv))
        (decl uint hkv (/ hq gqa_r))
        (decl uint q_dim (* n_q hd))
        (decl uint kv_dim (* n_kv hd))
        (decl uint qkv_dim (+ q_dim (* (u 2) kv_dim)))
        (decl ulong o_off (+ (* (call ulong t) (call ulong q_dim)) (call ulong (+ (* hq hd) tid))))
        (decl ulong q_off (+ (* (call ulong t) (call ulong qkv_dim)) (call ulong (+ (* hq hd) tid))))
        (decl float q_d  (ref qkv q_off))
        (decl float o_d  (ref attn_out o_off))
        (decl float do_d (ref d_attn o_off))
        (decl float dp (warp-sum (* o_d do_d)))
        (if (== lane (u 0)) ((set! (ref sR0 sg) dp)))
        (barrier)
        (decl float D_t (+ (+ (ref sR0 (int 0)) (ref sR0 (int 1)))
                           (+ (ref sR0 (int 2)) (ref sR0 (int 3)))))
        (if (== tid (u 0)) ((set! (ref d_dot_out (+ (* t n_q) hq)) D_t)))
        (barrier)
        (decl float lse (ref lse_in (+ (* t n_q) hq)))
        (decl float scale (call rsqrt (call float hd)))
        (decl float dq_acc (f 0.0))
        (decl uint k_sub (+ q_dim (+ (* hkv hd) tid)))
        (decl uint v_sub (+ (+ q_dim kv_dim) (+ (* hkv hd) tid)))
        (for (decl uint s (u 0)) (<= s t) (++ s)
          (decl ulong sb (* (call ulong s) (call ulong qkv_dim)))
          (decl float kd (ref qkv (+ sb (call ulong k_sub))))
          (decl float vd (ref qkv (+ sb (call ulong v_sub))))
          (decl float p_qk (warp-sum (* q_d kd)))
          (decl float p_dv (warp-sum (* do_d vd)))
          (if (== lane (u 0))
            ((set! (ref sR0 sg) p_qk)
             (set! (ref sR1 sg) p_dv)))
          (barrier)
          (decl float sc (* (+ (+ (ref sR0 (int 0)) (ref sR0 (int 1)))
                               (+ (ref sR0 (int 2)) (ref sR0 (int 3)))) scale))
          (decl float dP (+ (+ (ref sR1 (int 0)) (ref sR1 (int 1)))
                            (+ (ref sR1 (int 2)) (ref sR1 (int 3)))))
          (barrier)
          (decl float p (call exp (- sc lse)))
          (decl float dS (* (* p (- dP D_t)) scale))
          (+= dq_acc (* dS kd)))
        (set! (ref d_qkv q_off) dq_acc))))

(.def (DistillGqaAttnBwdDkvOp. self [TileOpBase.])
  op-family: 'eagle-distill-attn
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'batched-causal-gqa-flash-bwd-dkv
  op-kind: 'distill-attn dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 256
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_gqa_bwd_dkv"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_distill_gqa_bwd_dkv
        ((ro float qkv 0) (ro float d_attn 1) (ro float lse_in 2) (ro float d_dot_in 3)
         (rw float d_qkv 4)
         (const uint T 5) (const uint n_q 6) (const uint n_kv 7) (const uint hd 8))
        (local-array float sR0 4)
        (local-array float sR1 4)
        (if (< tid (u 4)) ((set! (ref sR0 tid) (f 0.0)) (set! (ref sR1 tid) (f 0.0))))
        (barrier)
        (decl uint hkv (gid-x))
        (decl uint s   (gid-y))
        (if (or (>= hkv n_kv) (>= s T) (>= tid hd)) ((return)))
        (decl uint gqa_r (/ n_q n_kv))
        (decl uint q_dim (* n_q hd))
        (decl uint kv_dim (* n_kv hd))
        (decl uint qkv_dim (+ q_dim (* (u 2) kv_dim)))
        (decl ulong sb (* (call ulong s) (call ulong qkv_dim)))
        (decl ulong k_off (+ sb (call ulong (+ q_dim (+ (* hkv hd) tid)))))
        (decl ulong v_off (+ sb (call ulong (+ (+ q_dim kv_dim) (+ (* hkv hd) tid)))))
        (decl float kd (ref qkv k_off))
        (decl float vd (ref qkv v_off))
        (decl float scale (call rsqrt (call float hd)))
        (decl float dk_acc (f 0.0))
        (decl float dv_acc (f 0.0))
        (for (decl uint g (u 0)) (< g gqa_r) (++ g)
          (decl uint hq (+ (* hkv gqa_r) g))
          (for (decl uint t s) (< t T) (++ t)
            (decl ulong q_off (+ (* (call ulong t) (call ulong qkv_dim)) (call ulong (+ (* hq hd) tid))))
            (decl ulong o_off (+ (* (call ulong t) (call ulong q_dim))   (call ulong (+ (* hq hd) tid))))
            (decl float q_d  (ref qkv q_off))
            (decl float do_d (ref d_attn o_off))
            (decl float p_qk (warp-sum (* q_d kd)))
            (decl float p_dv (warp-sum (* do_d vd)))
            (if (== lane (u 0))
              ((set! (ref sR0 sg) p_qk)
               (set! (ref sR1 sg) p_dv)))
            (barrier)
            (decl float sc (* (+ (+ (ref sR0 (int 0)) (ref sR0 (int 1)))
                                 (+ (ref sR0 (int 2)) (ref sR0 (int 3)))) scale))
            (decl float dP (+ (+ (ref sR1 (int 0)) (ref sR1 (int 1)))
                              (+ (ref sR1 (int 2)) (ref sR1 (int 3)))))
            (barrier)
            (decl float lse (ref lse_in   (+ (* t n_q) hq)))
            (decl float D_t (ref d_dot_in (+ (* t n_q) hq)))
            (decl float p (call exp (- sc lse)))
            (decl float dS (* (* p (- dP D_t)) scale))
            (+= dk_acc (* dS q_d))
            (+= dv_acc (* p do_d))))
        (set! (ref d_qkv k_off) dk_acc)
        (set! (ref d_qkv v_off) dv_acc))))

;; ---------------------------------------------------------------------------
;; 6. SwiGLU Elementwise Forward & Exact Analytic Backward
;; ---------------------------------------------------------------------------

(.def (DistillSwiGluFwdOp. self [TileOpBase.])
  op-family: 'eagle-distill-act
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'batched-swiglu-forward
  op-kind: 'distill-act dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 256
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_swiglu_fwd"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_distill_swiglu_fwd
        ((ro float G 0) (ro float U 1) (rw float Y 2) (const uint N 3))
        (decl uint i (+ (* (gid-1d) (u 256)) tid))
        (if (>= i N) ((return)))
        (decl float g (ref G i))
        (decl float s (/ (f 1.0) (+ (f 1.0) (call exp (neg g)))))
        (set! (ref Y i) (* (* g s) (ref U i))))))

(.def (DistillSwiGluBwdOp. self [TileOpBase.])
  op-family: 'eagle-distill-act
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'batched-swiglu-backward
  op-kind: 'distill-act dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 256
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_swiglu_bwd"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_distill_swiglu_bwd
        ((ro float G 0) (ro float U 1) (ro float dY 2)
         (rw float dG 3) (rw float dU 4) (const uint N 5))
        (decl uint i (+ (* (gid-1d) (u 256)) tid))
        (if (>= i N) ((return)))
        (decl float g  (ref G i))
        (decl float u  (ref U i))
        (decl float dy (ref dY i))
        (decl float s  (/ (f 1.0) (+ (f 1.0) (call exp (neg g)))))
        (decl float sg_v (* g s))
        (decl float dsilu (* s (+ (f 1.0) (* g (- (f 1.0) s)))))
        (set! (ref dG i) (* (* dy u) dsilu))
        (set! (ref dU i) (* dy sg_v)))))

;; ---------------------------------------------------------------------------
;; 7. Universal Frozen-Target `W_lm` / `output_norm` Shortlist FP32 Dequantizer
;;    Supports `F32 (0)`, `Q4_0 (2)`, `Q8_0 (8)`, `Q6_K (14)` in one portable op!
;; ---------------------------------------------------------------------------

(.def (DistillGatherWlmF32Op. self [TileOpBase.])
  op-family: 'eagle-distill-lm
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'universal-quant-shortlist-fp32-gather
  op-kind: 'distill-gather dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 256
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_gather_wlm_f32"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_distill_gather_wlm_f32
        ((ro uchar W_raw 0) (ro uint ids 1) (rw float W_out 2)
         (const uint K_sub 3) (const uint H 4) (const uint ggml_type 5))
        (decl uint col (+ (* (gid-x) (u 256)) tid))
        (decl uint s   (gid-y))
        (if (or (>= col H) (>= s K_sub)) ((return)))
        (decl uint tok (ref ids s))
        (decl float val (f 0.0))
        (if (== ggml_type (u 0))
          ((decl (gptr-ro float) wf (cast-ro float W_raw))
           (set! val (ref wf (+ (* (call ulong tok) (call ulong H)) (call ulong col)))))
          ((if (== ggml_type (u 2))
             ((decl uint nb  (shr H (u 5)))
              (decl uint blk (shr col (u 5)))
              (decl uint rem (bit-and col (u 31)))
              (decl (gptr-ro uchar) bp (+ W_raw (* (+ (* (call ulong tok) (call ulong nb)) (call ulong blk)) (ul 18))))
              (decl float d (ld-f16 bp))
              (decl uint bv (call uint (ref bp (+ (u 2) (bit-and rem (u 15))))))
              (decl uint q  (?: (< rem (u 16)) (bit-and bv (u 15)) (shr bv (u 4))))
              (set! val (* d (- (call float q) (f 8.0)))))
             ((if (== ggml_type (u 8))
                ((decl uint nb  (shr H (u 5)))
                 (decl uint blk (shr col (u 5)))
                 (decl uint rem (bit-and col (u 31)))
                 (decl (gptr-ro uchar) bp (+ W_raw (* (+ (* (call ulong tok) (call ulong nb)) (call ulong blk)) (ul 34))))
                 (decl float d (ld-f16 bp))
                 (decl (gptr-ro char) qs (cast-ro char (+ bp (u 2))))
                 (set! val (* d (call float (call int (ref qs rem))))))
                ((if (== ggml_type (u 14))
                   ((decl uint nb  (shr H (u 8)))
                    (decl uint blk (shr col (u 8)))
                    (decl uint rem (bit-and col (u 255)))
                    (decl (gptr-ro uchar) p (+ W_raw (* (+ (* (call ulong tok) (call ulong nb)) (call ulong blk)) (ul 210))))
                    (decl uint hi_i (shr rem (u 7)))
                    (decl uint r2   (bit-and rem (u 127)))
                    (decl uint qd   (shr r2 (u 5)))
                    (decl uint l    (bit-and r2 (u 31)))
                    (decl uint is_i (shr l (u 4)))
                    (decl (gptr-ro uchar) ql (+ p (* hi_i (u 64))))
                    (decl (gptr-ro uchar) qh (+ (+ p (u 128)) (* hi_i (u 32))))
                    (decl (gptr-ro char)  sc (cast-ro char (+ (+ p (u 192)) (* hi_i (u 8)))))
                    (decl float d (ld-f16 (+ p (u 208))))
                    (decl uint ql_b (call uint (?: (or (== qd (u 0)) (== qd (u 2))) (ref ql l) (ref ql (+ l (u 32))))))
                    (decl uint lo (?: (< qd (u 2)) (bit-and ql_b (u 15)) (shr ql_b (u 4))))
                    (decl uint hi (bit-and (shr (call uint (ref qh l)) (* qd (u 2))) (u 3)))
                    (set! val (* (* d (call float (call int (ref sc (+ is_i (* qd (u 2)))))))
                                 (call float (- (call int (bit-or lo (shl hi (u 4)))) (int 32)))))))))))))
        (set! (ref W_out (+ (* (call ulong s) (call ulong H)) (call ulong col))) val))))

;; ---------------------------------------------------------------------------
;; 8. Fused Softmax KL-Divergence + Cross-Entropy Loss & Logit Gradient
;;    `T` TGs x `256t`, optional Gemma softcap, exact Top-1/Top-3 metrics.
;; ---------------------------------------------------------------------------

(.def (DistillKlLossGradOp. self [TileOpBase.])
  op-family: 'eagle-distill-loss
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'fused-softmax-kl-ce-logit-gradient
  op-kind: 'distill-loss dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 256
  sram-bytes: 160 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_kl_loss_grad"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_distill_kl_loss_grad
        ((ro float logits_dft 0) (ro float logits_tgt 1) (ro uint gold_idx 2)
         (rw float d_logits 3) (rw float row_metrics 4)
         (const uint T 5) (const uint K_sub 6) (const float temp 7)
         (const float w_kl 8) (const float w_ce 9) (const float softcap 10))
        (local-array float sM0 8)
        (local-array float sM1 8)
        (local-array float sZ0 8)
        (local-array float sZ1 8)
        (local-array uint  sGt 8)
        (decl uint t (gid-1d))
        (if (>= t T) ((return)))
        (decl ulong row (* (call ulong t) (call ulong K_sub)))
        (decl uint gidx (ref gold_idx t))
        (decl float inv_t (/ (f 1.0) (call max temp (f 1e-4))))
        ;; Pass 1: row maxima (after optional softcap)
        (decl float m_d (neg (f 1e+30)))
        (decl float m_t (neg (f 1e+30)))
        (for (decl uint i tid) (< i K_sub) (+= i (u 256))
          (decl float ld (ref logits_dft (+ row (call ulong i))))
          (decl float lt (ref logits_tgt (+ row (call ulong i))))
          (if (> softcap (f 0.0))
            ((set! ld (* softcap (call tanh (call clamp (/ ld softcap) (neg (f 20.0)) (f 20.0)))))
             (set! lt (* softcap (call tanh (call clamp (/ lt softcap) (neg (f 20.0)) (f 20.0)))))))
          (set! m_d (call max m_d ld))
          (set! m_t (call max m_t lt)))
        (set! m_d (warp-max m_d))
        (set! m_t (warp-max m_t))
        (if (== lane (u 0))
          ((set! (ref sM0 sg) m_d) (set! (ref sM1 sg) m_t)))
        (barrier)
        (if (== tid (u 0))
          ((decl float gd (neg (f 1e+30))) (decl float gt (neg (f 1e+30)))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w)
             (set! gd (call max gd (ref sM0 w)))
             (set! gt (call max gt (ref sM1 w))))
           (set! (ref sM0 (int 0)) gd) (set! (ref sM1 (int 0)) gt)))
        (barrier)
        (decl float gd (ref sM0 (int 0)))
        (decl float gt (ref sM1 (int 0)))
        (decl float g_val (neg (f 1e+30)))
        (if (< gidx K_sub)
          ((set! g_val (ref logits_dft (+ row (call ulong gidx))))
           (if (> softcap (f 0.0))
             ((set! g_val (* softcap (call tanh (call clamp (/ g_val softcap) (neg (f 20.0)) (f 20.0)))))))))
        ;; Pass 2: Softmax denominators Z_d (at temp and 1.0) & Z_t (at temp), plus gold rank
        (decl float zd_t (f 0.0)) (decl float zt_t (f 0.0)) (decl float zd_1 (f 0.0))
        (decl uint higher (u 0))
        (for (decl uint i tid) (< i K_sub) (+= i (u 256))
          (decl float ld (ref logits_dft (+ row (call ulong i))))
          (decl float lt (ref logits_tgt (+ row (call ulong i))))
          (if (> softcap (f 0.0))
            ((set! ld (* softcap (call tanh (call clamp (/ ld softcap) (neg (f 20.0)) (f 20.0)))))
             (set! lt (* softcap (call tanh (call clamp (/ lt softcap) (neg (f 20.0)) (f 20.0)))))))
          (if (> ld g_val) ((+= higher (u 1))))
          (+= zd_t (call exp (call max (neg (f 60.0)) (* (- ld gd) inv_t))))
          (+= zt_t (call exp (call max (neg (f 60.0)) (* (- lt gt) inv_t))))
          (+= zd_1 (call exp (call max (neg (f 60.0)) (- ld gd)))))
        (set! zd_t (warp-sum zd_t))
        (set! zt_t (warp-sum zt_t))
        (set! zd_1 (warp-sum zd_1))
        (decl float hf (warp-sum (call float higher)))
        (if (== lane (u 0))
          ((set! (ref sZ0 sg) zd_t) (set! (ref sZ1 sg) zt_t)
           (set! (ref sM0 sg) zd_1) (set! (ref sGt sg) (call uint hf))))
        (barrier)
        (if (== tid (u 0))
          ((decl float tzd (f 0.0)) (decl float tzt (f 0.0)) (decl float tz1 (f 0.0)) (decl uint tr (u 0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w)
             (+= tzd (ref sZ0 w)) (+= tzt (ref sZ1 w)) (+= tz1 (ref sM0 w)) (+= tr (ref sGt w)))
           (set! (ref sZ0 (int 0)) (call max tzd (f 1e-30)))
           (set! (ref sZ1 (int 0)) (call max tzt (f 1e-30)))
           (set! (ref sM0 (int 0)) (call max tz1 (f 1e-30)))
           (set! (ref sGt (int 0)) tr)))
        (barrier)
        (decl float inv_zd (/ (f 1.0) (ref sZ0 (int 0))))
        (decl float inv_zt (/ (f 1.0) (ref sZ1 (int 0))))
        (decl float inv_z1 (/ (f 1.0) (ref sM0 (int 0))))
        (decl float log_zd (call log (ref sZ0 (int 0))))
        (decl float log_zt (call log (ref sZ1 (int 0))))
        (decl float inv_T (/ (f 1.0) (call float T)))
        (decl float kl_loc (f 0.0))
        ;; Pass 3: Write exact `d_logits[t, i]` + accumulate KL loss
        (for (decl uint i tid) (< i K_sub) (+= i (u 256))
          (decl float ld_raw (ref logits_dft (+ row (call ulong i))))
          (decl float lt_raw (ref logits_tgt (+ row (call ulong i))))
          (decl float ld ld_raw) (decl float lt lt_raw)
          (decl float cap_d (f 1.0))
          (if (> softcap (f 0.0))
            ((decl float td (call tanh (call clamp (/ ld_raw softcap) (neg (f 20.0)) (f 20.0))))
             (decl float tt (call tanh (call clamp (/ lt_raw softcap) (neg (f 20.0)) (f 20.0))))
             (set! ld (* softcap td))
             (set! lt (* softcap tt))
             (set! cap_d (- (f 1.0) (* td td)))))
          (decl float lpd (- (* (- ld gd) inv_t) log_zd))
          (decl float lpt (- (* (- lt gt) inv_t) log_zt))
          (decl float pd_t (* (call exp (call max (neg (f 60.0)) (* (- ld gd) inv_t))) inv_zd))
          (decl float pt_t (* (call exp (call max (neg (f 60.0)) (* (- lt gt) inv_t))) inv_zt))
          (decl float pd_1 (* (call exp (call max (neg (f 60.0)) (- ld gd))) inv_z1))
          (+= kl_loc (* pt_t (- lpt lpd)))
          (decl float g_kl (* (* w_kl temp) (- pd_t pt_t)))
          (decl float g_ce (?: (< gidx K_sub)
                               (* w_ce (- pd_1 (?: (== i gidx) (f 1.0) (f 0.0))))
                               (f 0.0)))
          (set! (ref d_logits (+ row (call ulong i))) (* (* (+ g_kl g_ce) inv_T) cap_d)))
        (set! kl_loc (warp-sum kl_loc))
        (if (== lane (u 0)) ((set! (ref sZ0 sg) kl_loc)))
        (barrier)
        (if (== tid (u 0))
          ((decl float kl_tot (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= kl_tot (ref sZ0 w)))
           (decl float ce_v (?: (< gidx K_sub) (- (call log (ref sM0 (int 0))) (- g_val gd)) (f 0.0)))
           (decl uint rank (ref sGt (int 0)))
           (decl uint mb (shl t (u 2)))
           (set! (ref row_metrics mb)           (call max (f 0.0) kl_tot))
           (set! (ref row_metrics (+ mb (u 1))) (call max (f 0.0) ce_v))
           (set! (ref row_metrics (+ mb (u 2))) (?: (and (< gidx K_sub) (== rank (u 0))) (f 1.0) (f 0.0)))
           (set! (ref row_metrics (+ mb (u 3))) (?: (and (< gidx K_sub) (< rank (u 3)))  (f 1.0) (f 0.0))))))))

;; ---------------------------------------------------------------------------
;; 9. Fused GPU AdamW Parameter Optimizer (`mg_distill_adamw_step`)
;;    Includes decoupled weight decay, per-element gradient clip, and zero-grad!
;; ---------------------------------------------------------------------------

(.def (DistillAdamWOp. self [TileOpBase.])
  op-family: 'eagle-distill-opt
  feature-name: 'eagle-pure-scheme-distill
  impl-name: 'fused-fp32-adamw-clip-zero-grad
  op-kind: 'distill-opt dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_distill"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 256
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_distill_adamw_step"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_distill_adamw_step
        ((rw float W 0) (rw float G 1) (rw float M 2) (rw float V 3)
         (ro float cfg 4) (const uint N 5))
        (decl uint i (+ (* (gid-1d) (u 256)) tid))
        (if (>= i N) ((return)))
        (decl float lr      (ref cfg (int 0)))
        (decl float beta1   (ref cfg (int 1)))
        (decl float beta2   (ref cfg (int 2)))
        (decl float inv_bc1 (ref cfg (int 3)))
        (decl float inv_bc2 (ref cfg (int 4)))
        (decl float wd      (ref cfg (int 5)))
        (decl float eps     (ref cfg (int 6)))
        (decl float clip_v  (ref cfg (int 7)))
        (decl float g (call clamp (ref G i) (neg clip_v) clip_v))
        (set! (ref G i) (f 0.0))
        (decl float m (+ (* beta1 (ref M i)) (* (- (f 1.0) beta1) g)))
        (decl float v (+ (* beta2 (ref V i)) (* (- (f 1.0) beta2) (* g g))))
        (set! (ref M i) m)
        (set! (ref V i) v)
        (decl float mh (* m inv_bc1))
        (decl float vh (* v inv_bc2))
        (decl float w (ref W i))
        (set! w (- (* w (- (f 1.0) (* lr wd))) (* lr (/ mh (+ (call sqrt vh) eps)))))
        (set! (ref W i) w))))

(def +eagle-distill-op-catalog+
  (list
    (.cc DistillGemmOp. gemm-mode: 'nt)
    (.cc DistillGemmOp. gemm-mode: 'nn)
    (.cc DistillGemmOp. gemm-mode: 'tn)
    DistillRmsNormFwdOp.
    DistillRmsNormBwdOp.
    DistillElemOp.
    DistillRopeQkvOp.
    DistillGqaAttnFwdOp.
    DistillGqaAttnBwdDqOp.
    DistillGqaAttnBwdDkvOp.
    DistillSwiGluFwdOp.
    DistillSwiGluBwdOp.
    DistillGatherWlmF32Op.
    DistillKlLossGradOp.
    DistillAdamWOp.))

(def (emit-eagle-distill-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +eagle-distill-op-catalog+ lowering))
