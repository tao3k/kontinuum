;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0073 Phase 3B + Phase 5 + Phase 6 (Track 2): Single-Source Pure `compiler/abi/c/tree` CST
;;; Apple Silicon Metal Kernel Family for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`):
;;;   Zero hand-written MSL strings — all 16 kernels (9 core + 7 layer-fusion from
;;;   `qwen4-moe-layer-ast.ss`) are authored purely via `compiler/abi/gpu-dsl` ->
;;;   `compiler/abi/c/tree` CST, verified Audit0ULP-clean and <= 16 KiB static TG SRAM:
;;;     1. `kont_msl_qwen4_rmsnorm_zc_f32`         (32 B SRAM, 256t zero-centered Group-RMSNorm)
;;;     2. `kont_msl_qwen4_hc_pre_mix_f32`         (2096 B SRAM, 256t 4-stream HC pre-mix + alpha)
;;;     3. `kont_msl_qwen4_hc_post_inject_f32`     (0 B SRAM, 1D 4-stream HC residual post-inject)
;;;     4. `kont_msl_qwen4_qsa_compress_block_f32` (32 B SRAM, 256t QSA 4-tok mean + ZC-RMS + RoPE)
;;;     5. `kont_msl_qwen4_qsa_index_score_f32`    (0 B SRAM, 4SG/TG ReLU-summed MQA block scorer)
;;;     6. `kont_msl_qwen4_ple_gather_bf16_f32`    (0 B SRAM, bit-exact BF16->F32 16-head PLE gather)
;;;     7. `kont_msl_qwen4_quant_matvec_f32`       (0 B SRAM, 4SG/TG F32/F16/BF16/Q4_0/MXFP4 GEMV)
;;;     8. `kont_msl_qwen4_moe_gate_up_silu_f32`   (0 B SRAM, 4SG/TG fused top-k MoE gate*up SiLU)
;;;     9. `kont_msl_qwen4_moe_down_accum_f32`     (0 B SRAM, 4SG/TG fused top-k MoE down+weight accum)
;;;
;;; Compiled AOT Actor-Fanout shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/shader-bundle-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/stratum-tile
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/qwen-moe-layer-ast)

(export (import: :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/qwen-moe-layer-ast)
        stage-msl-qwen4-rmsnorm-zc
        stage-msl-qwen4-hc-pre-mix
        stage-msl-qwen4-hc-post-inject
        stage-msl-qwen4-qsa-compress-block
        stage-msl-qwen4-qsa-index-score
        stage-msl-qwen4-ple-gather-bf16
        stage-msl-qwen4-quant-matvec
        stage-msl-qwen4-moe-gate-up-silu
        stage-msl-qwen4-moe-down-accum
        stage-msl-qwen4-moe-suite
        emit-qwen4-moe-bundle)

(def +qwen4-max-sram-bytes+ 16384) ;; 16 KiB static threadgroup SRAM ceiling

(def (%qwen4-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%qwen4-finalize (op : :string) (fn-name : :string) (dim : :fixnum) (cst : c-node))
  => staged-msl-kernel
  (%qwen4-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim cst #t +qwen4-max-sram-bytes+)))

;;; =========================================================================
;;; Shared Inline Activation Helpers (Deduplicated in Bundle Assembly)
;;; =========================================================================

(def +qwen4-act-helpers-cst+
  (list
    (gpu-dsl-inline #f float qwen4_sigmoid ((float x))
      (return (/ (f 1.0) (+ (f 1.0) (expf (neg x))))))
    (gpu-dsl-inline #f float qwen4_silu ((float x))
      (return (/ x (+ (f 1.0) (expf (neg x))))))))

;;; =========================================================================
;;; 1. Zero-Centered `(1 + w)` Group-RMSNorm (256 threads, 32 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-rmsnorm-zc (dim : :fixnum := 2048)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_rmsnorm_zc_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4RmsNormZcParams
               (uint B) (uint n_streams) (uint H) (uint has_w)
               (float eps) (uint _pad0) (uint _pad1) (uint _pad2))
             (kernel ,fn-name
               (((device const float*)           x    (buffer 0))
                ((device const float*)           w    (buffer 1))
                ((device float*)                 out  (buffer 2))
                ((constant Qwen4RmsNormZcParams&) p   (buffer 3))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sgi  simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               (const-decl uint row (field tgid x))
               (const-decl uint total_rows (* (field p B) (field p n_streams)))
               (when (or (>= row total_rows) (== (field p H) 0)) (return))
               (const-decl uint stream (% row (field p n_streams)))
               (const-decl ulong x_base (* (call ulong row) (call ulong (field p H))))
               (const-decl ulong w_base (* (call ulong stream) (call ulong (field p H))))
               (tg-array float sg 8)
               (decl float ss (f 0.0))
               (for (decl uint i tid) (< i (field p H)) (+= i 256)
                 (const-decl float v (ref x (+ x_base (call ulong i))))
                 (+= ss (* v v)))
               (set! ss (call simd_sum ss))
               (when (== lane 0)
                 (set! (ref sg sgi) ss))
               (tg-barrier)
               (const-decl float tot
                 (+ (ref sg 0) (ref sg 1) (ref sg 2) (ref sg 3)
                    (ref sg 4) (ref sg 5) (ref sg 6) (ref sg 7)))
               (const-decl float ir
                 (/ (f 1.0) (sqrtf (+ (* tot (/ (f 1.0) (call float (field p H)))) (field p eps)))))
               (for (decl uint i tid) (< i (field p H)) (+= i 256)
                 (const-decl float scale
                   (?: (!= (field p has_w) 0)
                       (+ (f 1.0) (ref w (+ w_base (call ulong i))))
                       (f 1.0)))
                 (set! (ref out (+ x_base (call ulong i)))
                       (* (* (ref x (+ x_base (call ulong i))) ir) scale)))))))
    (%qwen4-finalize "qwen4_rmsnorm_zc_f32" fn-name dim cst)))

;;; =========================================================================
;;; 2. 4-Stream Hyper-Connection Pre-Mix + Alpha Inject (256 threads, 2096 B SRAM)
;;;    Stores only `inv_rms[4]` (16 B) + `z_buf[512]` (2048 B) + `sg[8]` (32 B)
;;;    in threadgroup SRAM, normalizing `h_hat` on-the-fly for arbitrary `H`.
;;; =========================================================================

(def (stage-msl-qwen4-hc-pre-mix (dim : :fixnum := 2048)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_hc_pre_mix_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4HcPreMixParams
               (uint B) (uint H) (uint lowrank) (uint has_inject)
               (float eps) (uint _pad0) (uint _pad1) (uint _pad2))
             ,@+qwen4-act-helpers-cst+
             (kernel ,fn-name
               (((device const float*)           h_4H        (buffer 0))
                ((device const float*)           hc_norm_w   (buffer 1))
                ((device const float*)           w_down      (buffer 2))
                ((device const float*)           w_up        (buffer 3))
                ((device const float*)           w_inject    (buffer 4))
                ((device float*)                 out_x_H     (buffer 5))
                ((device float*)                 out_alpha_4 (buffer 6))
                ((constant Qwen4HcPreMixParams&) p           (buffer 7))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sgi  simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               (const-decl uint b (field tgid x))
               (when (or (>= b (field p B)) (== (field p H) 0)
                         (== (field p lowrank) 0) (> (field p lowrank) 512))
                 (return))
               (const-decl uint H (field p H))
               (const-decl uint CH (* 4 H))
               (const-decl ulong H_ul (call ulong H))
               (const-decl ulong CH_ul (call ulong CH))
               (const-decl ulong h_base (* (call ulong b) CH_ul))
               (const-decl float inv_h (/ (f 1.0) (call float H)))
               (tg-array float sg 8)
               (tg-array float inv_rms 4)
               (tg-array float z_buf 512)
               ;; Phase 1: Per-stream inv_rms[0..3]
               (for (decl uint c 0) (< c 4) (++ c)
                 (const-decl ulong c_off (* (call ulong c) H_ul))
                 (decl float ss (f 0.0))
                 (for (decl uint i tid) (< i H) (+= i 256)
                   (const-decl float v (ref h_4H (+ h_base c_off (call ulong i))))
                   (+= ss (* v v)))
                 (set! ss (call simd_sum ss))
                 (when (== lane 0)
                   (set! (ref sg sgi) ss))
                 (tg-barrier)
                 (when (== tid 0)
                   (const-decl float tot
                     (+ (ref sg 0) (ref sg 1) (ref sg 2) (ref sg 3)
                        (ref sg 4) (ref sg 5) (ref sg 6) (ref sg 7)))
                   (set! (ref inv_rms c) (/ (f 1.0) (sqrtf (+ (* tot inv_h) (field p eps))))))
                 (tg-barrier))
               ;; Phase 2: z_buf[r] = silu(0.25f * dot(w_down[r], h_hat))
               (for (decl uint r sgi) (< r (field p lowrank)) (+= r 8)
                 (const-decl ulong wd_base (* (call ulong r) CH_ul))
                 (decl float acc (f 0.0))
                 (for (decl uint c 0) (< c 4) (++ c)
                   (const-decl float ir (ref inv_rms c))
                   (const-decl ulong c_off (* (call ulong c) H_ul))
                   (for (decl uint i lane) (< i H) (+= i 32)
                     (const-decl ulong idx (+ c_off (call ulong i)))
                     (const-decl float hh
                       (* (* (ref h_4H (+ h_base idx)) ir) (+ (f 1.0) (ref hc_norm_w idx))))
                     (+= acc (* (ref w_down (+ wd_base idx)) hh))))
                 (set! acc (call simd_sum acc))
                 (when (== lane 0)
                   (set! (ref z_buf r) (call qwen4_silu (* (f 0.25) acc)))))
               (tg-barrier)
               ;; Phase 3: out_x[i] = 0.25f * sum_c sigmoid(dot(w_up[c*H+i], z_buf)) * h_hat[c,i]
               (const-decl ulong x_base (* (call ulong b) H_ul))
               (const-decl ulong lr_ul (call ulong (field p lowrank)))
               (for (decl uint i tid) (< i H) (+= i 256)
                 (decl float sum_x (f 0.0))
                 (for (decl uint c 0) (< c 4) (++ c)
                   (const-decl ulong idx (+ (* (call ulong c) H_ul) (call ulong i)))
                   (const-decl float hh
                     (* (* (ref h_4H (+ h_base idx)) (ref inv_rms c))
                        (+ (f 1.0) (ref hc_norm_w idx))))
                   (const-decl ulong wu_base (* idx lr_ul))
                   (decl float u (f 0.0))
                   (for (decl uint r 0) (< r (field p lowrank)) (++ r)
                     (+= u (* (ref w_up (+ wu_base (call ulong r))) (ref z_buf r))))
                   (+= sum_x (* (call qwen4_sigmoid u) hh)))
                 (set! (ref out_x_H (+ x_base (call ulong i))) (* (f 0.25) sum_x)))
               ;; Phase 4: alpha[c] = 2.0f * sigmoid(0.25f * dot(w_inject[c], h_hat))
               (when (and (!= (field p has_inject) 0) (< sgi 4))
                 (const-decl ulong wi_base (* (call ulong sgi) CH_ul))
                 (decl float acc (f 0.0))
                 (for (decl uint c 0) (< c 4) (++ c)
                   (const-decl float ir (ref inv_rms c))
                   (const-decl ulong c_off (* (call ulong c) H_ul))
                   (for (decl uint i lane) (< i H) (+= i 32)
                     (const-decl ulong idx (+ c_off (call ulong i)))
                     (const-decl float hh
                       (* (* (ref h_4H (+ h_base idx)) ir) (+ (f 1.0) (ref hc_norm_w idx))))
                     (+= acc (* (ref w_inject (+ wi_base idx)) hh))))
                 (set! acc (call simd_sum acc))
                 (when (== lane 0)
                   (set! (ref out_alpha_4 (+ (* (call ulong b) (ul 4)) (call ulong sgi)))
                         (* (f 2.0) (call qwen4_sigmoid (* (f 0.25) acc))))))))))
    (%qwen4-finalize "qwen4_hc_pre_mix_f32" fn-name dim cst)))

;;; =========================================================================
;;; 3. 4-Stream Hyper-Connection Residual Post-Inject (0 B SRAM, 1D Grid)
;;; =========================================================================

(def (stage-msl-qwen4-hc-post-inject (dim : :fixnum := 2048)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_hc_post_inject_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4HcPostInjectParams (uint B) (uint H) (uint _pad0) (uint _pad1))
             (kernel ,fn-name
               (((device float*)                     h_4H    (buffer 0))
                ((device const float*)               y_H     (buffer 1))
                ((device const float*)               alpha_4 (buffer 2))
                ((constant Qwen4HcPostInjectParams&) p       (buffer 3))
                (uint gid thread_position_in_grid))
               (const-decl uint H (field p H))
               (const-decl uint total (* (* (field p B) 4) H))
               (when (or (>= gid total) (== H 0)) (return))
               (const-decl uint bc (/ gid H))
               (const-decl uint i (- gid (* bc H)))
               (const-decl uint b (shr bc 2))
               (const-decl ulong h_idx (call ulong gid))
               (const-decl float a (ref alpha_4 (call ulong bc)))
               (const-decl float y (ref y_H (+ (* (call ulong b) (call ulong H)) (call ulong i))))
               (set! (ref h_4H h_idx) (+ (ref h_4H h_idx) (* a y)))))))
    (%qwen4-finalize "qwen4_hc_post_inject_f32" fn-name dim cst)))

;;; =========================================================================
;;; 4. QSA 4-Token Compressed-Key Block Average + ZC-RMSNorm + Partial RoPE
;;;    (256 threads, 32 B SRAM, arbitrary D)
;;; =========================================================================

(def (stage-msl-qwen4-qsa-compress-block (dim : :fixnum := 128)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_qsa_compress_block_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4QsaCompressParams
               (uint G) (uint D) (uint rotary_dim) (uint base_block_idx)
               (uint has_w) (float rope_theta) (float eps) (uint _pad0))
             (kernel ,fn-name
               (((device const float*)             k_raw     (buffer 0))
                ((device const float*)             k_ln_w    (buffer 1))
                ((device float*)                   out_k_bar (buffer 2))
                ((constant Qwen4QsaCompressParams&) p        (buffer 3))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sgi  simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               (const-decl uint g (field tgid x))
               (const-decl uint D (field p D))
               (when (or (>= g (field p G)) (== D 0)) (return))
               (const-decl ulong D_ul (call ulong D))
               (const-decl ulong k_base (* (* (call ulong g) (ul 4)) D_ul))
               (const-decl ulong o_base (* (call ulong g) D_ul))
               (tg-array float sg 8)
               (decl float ss (f 0.0))
               ;; Pass 1: 4-token F32 block average + sum of squares
               (for (decl uint d tid) (< d D) (+= d 256)
                 (const-decl ulong du (call ulong d))
                 (const-decl float m
                   (* (f 0.25)
                      (+ (ref k_raw (+ k_base du))
                         (ref k_raw (+ k_base D_ul du))
                         (ref k_raw (+ k_base (* (ul 2) D_ul) du))
                         (ref k_raw (+ k_base (* (ul 3) D_ul) du)))))
                 (set! (ref out_k_bar (+ o_base du)) m)
                 (+= ss (* m m)))
               (set! ss (call simd_sum ss))
               (when (== lane 0)
                 (set! (ref sg sgi) ss))
               (tg-barrier)
               (const-decl float tot
                 (+ (ref sg 0) (ref sg 1) (ref sg 2) (ref sg 3)
                    (ref sg 4) (ref sg 5) (ref sg 6) (ref sg 7)))
               (const-decl float ir
                 (/ (f 1.0) (sqrtf (+ (* tot (/ (f 1.0) (call float D))) (field p eps)))))
               ;; Pass 2: Zero-centered (1 + k_ln_w) RMSNorm
               (for (decl uint d tid) (< d D) (+= d 256)
                 (const-decl ulong du (call ulong d))
                 (const-decl float scale
                   (?: (!= (field p has_w) 0) (+ (f 1.0) (ref k_ln_w du)) (f 1.0)))
                 (set! (ref out_k_bar (+ o_base du))
                       (* (* (ref out_k_bar (+ o_base du)) ir) scale)))
               ;; Pass 3: Partial NeoX RoPE on [0..rotary_dim) at block_start_pos = (base+g)*4
               (dev-barrier)
               (const-decl uint r_raw (?: (<= (field p rotary_dim) D) (field p rotary_dim) D))
               (const-decl uint half_r (shr r_raw 1))
               (const-decl uint rdim (shl half_r 1))
               (when (and (> half_r 0) (> (field p rope_theta) (f 0.0)))
                 (const-decl float pos (call float (* (+ (field p base_block_idx) g) 4)))
                 (for (decl uint idx tid) (< idx half_r) (+= idx 256)
                   (const-decl float ang
                     (/ pos (call pow (field p rope_theta)
                                  (/ (* (f 2.0) (call float idx)) (call float rdim)))))
                   (const-decl float c (call cos ang))
                   (const-decl float s (call sin ang))
                   (const-decl ulong i0 (+ o_base (call ulong idx)))
                   (const-decl ulong i1 (+ o_base (call ulong (+ idx half_r))))
                   (const-decl float x0 (ref out_k_bar i0))
                   (const-decl float x1 (ref out_k_bar i1))
                   (set! (ref out_k_bar i0) (- (* x0 c) (* x1 s)))
                   (set! (ref out_k_bar i1) (+ (* x0 s) (* x1 c)))))))))
    (%qwen4-finalize "qwen4_qsa_compress_block_f32" fn-name dim cst)))

;;; =========================================================================
;;; 5. QSA Compressed-Key Block Scorer (128 threads = 4 SG/TG, 0 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-qsa-index-score (dim : :fixnum := 128)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_qsa_index_score_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4QsaScoreParams (uint G) (uint n_q_heads) (uint D) (uint _pad0))
             (kernel ,fn-name
               (((device const float*)          q_idx      (buffer 0))
                ((device const float*)          k_bars     (buffer 1))
                ((device float*)                out_scores (buffer 2))
                ((constant Qwen4QsaScoreParams&) p         (buffer 3))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  sgi  simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               (const-decl uint g (+ (* (field tgid x) 4) sgi))
               (const-decl uint D (field p D))
               (when (or (>= g (field p G)) (== D 0)) (return))
               (const-decl ulong D_ul (call ulong D))
               (const-decl ulong k_base (* (call ulong g) D_ul))
               (decl float sc (f 0.0))
               (for (decl uint h 0) (< h (field p n_q_heads)) (++ h)
                 (const-decl ulong q_base (* (call ulong h) D_ul))
                 (decl float dot (f 0.0))
                 (for (decl uint d lane) (< d D) (+= d 32)
                   (const-decl ulong du (call ulong d))
                   (+= dot (* (ref q_idx (+ q_base du)) (ref k_bars (+ k_base du)))))
                 (set! dot (call simd_sum dot))
                 (+= sc (call max (f 0.0) dot)))
               (when (== lane 0)
                 (set! (ref out_scores (call ulong g)) (* sc (rsqrt (call float D)))))))))
    (%qwen4-finalize "qwen4_qsa_index_score_f32" fn-name dim cst)))

;;; =========================================================================
;;; 6. Single-Layer `layers.1` 16-Head PLE BF16->F32 Gather (0 B SRAM, 0-ULP)
;;; =========================================================================

(def (stage-msl-qwen4-ple-gather-bf16 (dim : :fixnum := 128)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_ple_gather_bf16_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4PleGatherParams
               (ulong n_rows) (uint B) (uint n_heads) (uint head_dim) (uint _pad0))
             (kernel ,fn-name
               (((device const ulong*)           row_idx    (buffer 0))
                ((device const ushort*)          table_bf16 (buffer 1))
                ((device float*)                 out_f32    (buffer 2))
                ((constant Qwen4PleGatherParams&) p         (buffer 3))
                (uint2 gid thread_position_in_grid))
               (const-decl uint d (field gid x))
               (const-decl uint bh (field gid y))
               (const-decl uint total_bh (* (field p B) (field p n_heads)))
               (when (or (>= d (field p head_dim)) (>= bh total_bh)) (return))
               (const-decl ulong hd_ul (call ulong (field p head_dim)))
               (const-decl ulong dst_off (+ (* (call ulong bh) hd_ul) (call ulong d)))
               (const-decl ulong row (ref row_idx (call ulong bh)))
               (when (>= row (field p n_rows))
                 (set! (ref out_f32 dst_off) (f 0.0))
                 (return))
               (const-decl ushort bits (ref table_bf16 (+ (* row hd_ul) (call ulong d))))
               (set! (ref out_f32 dst_off)
                     (call-t as_type (float) (shl (call uint bits) 16)))))))
    (%qwen4-finalize "qwen4_ple_gather_bf16_f32" fn-name dim cst)))

;;; =========================================================================
;;; Shared Quantized Dot-Product Helpers (F32 / F16 / BF16 / Q4_0 / MXFP4)
;;; =========================================================================

(def +qwen4-quant-helpers-cst+
  (list
    (gpu-dsl-inline #f float kont_q4_e2m1_val ((uint nib))
      (const-static-array float lut 16
        ((f 0.0) (f 0.5) (f 1.0) (f 1.5) (f 2.0) (f 3.0) (f 4.0) (f 6.0)
         (f 0.0) (f -0.5) (f -1.0) (f -1.5) (f -2.0) (f -3.0) (f -4.0) (f -6.0)))
      (return (ref lut (bit-and nib 15))))
    (gpu-dsl-inline #f float kont_q4_dot_row_simd
      (((device const uchar*) W)
       (ulong row_base)
       ((device const float*) x)
       (uint K)
       (uint dtype)
       (uint lane))
      (decl float acc (f 0.0))
      (if (== dtype 2)
        ((const-decl uint nb (shr K 5))
         (const-decl uint lo_lane (bit-and lane 15))
         (for (decl uint b 0) (< b nb) (++ b)
           (const-decl ulong blk (+ row_base (* (call ulong b) (ul 18))))
           (const-decl uint d16
             (bit-or (call uint (ref W blk))
                     (shl (call uint (ref W (+ blk (ul 1)))) 8)))
           (const-decl float d (f16-bits-to-f32 d16))
           (const-decl uchar qb (ref W (+ blk (ul 2) (call ulong lo_lane))))
           (const-decl uint nib
             (?: (< lane 16) (bit-and (call uint qb) 15) (shr (call uint qb) 4)))
           (const-decl float w (* (call float (- (call int nib) (int 8))) d))
           (+= acc (* w (ref x (+ (shl (call ulong b) 5) (call ulong lane)))))))
        ((if (== dtype 10)
           ((const-decl uint nb (shr K 5))
            (const-decl uint lo_lane (bit-and lane 15))
            (for (decl uint b 0) (< b nb) (++ b)
              (const-decl ulong blk (+ row_base (* (call ulong b) (ul 17))))
              (const-decl uint e (call uint (ref W blk)))
              (const-decl float s
                (?: (== e 255)
                    (f 0.0)
                    (call-t as_type (float) (?: (== e 0) (u 4194304) (shl e 23)))))
              (const-decl uchar qb (ref W (+ blk (ul 1) (call ulong lo_lane))))
              (const-decl uint nib
                (?: (< lane 16) (bit-and (call uint qb) 15) (shr (call uint qb) 4)))
              (const-decl float w (* (call kont_q4_e2m1_val nib) s))
              (+= acc (* w (ref x (+ (shl (call ulong b) 5) (call ulong lane)))))))
           ((if (== dtype 0)
              ((for (decl uint k lane) (< k K) (+= k 32)
                 (const-decl ulong off (+ row_base (* (call ulong k) (ul 4))))
                 (const-decl uint bits
                   (bit-or (call uint (ref W off))
                           (shl (call uint (ref W (+ off (ul 1)))) 8)
                           (shl (call uint (ref W (+ off (ul 2)))) 16)
                           (shl (call uint (ref W (+ off (ul 3)))) 24)))
                 (+= acc (* (call-t as_type (float) bits) (ref x (call ulong k))))))
              ((if (== dtype 1)
                 ((for (decl uint k lane) (< k K) (+= k 32)
                    (const-decl ulong off (+ row_base (* (call ulong k) (ul 2))))
                    (const-decl uint bits
                      (bit-or (call uint (ref W off))
                              (shl (call uint (ref W (+ off (ul 1)))) 8)))
                    (+= acc (* (f16-bits-to-f32 bits) (ref x (call ulong k))))))
                 ((when (== dtype 3)
                    (for (decl uint k lane) (< k K) (+= k 32)
                      (const-decl ulong off (+ row_base (* (call ulong k) (ul 2))))
                      (const-decl uint bits
                        (shl (bit-or (call uint (ref W off))
                                     (shl (call uint (ref W (+ off (ul 1)))) 8))
                             16))
                      (+= acc (* (call-t as_type (float) bits) (ref x (call ulong k))))))))))))))
      (return (call simd_sum acc)))))

;;; =========================================================================
;;; 7. Quantized Row-Slice GEMV (128 threads = 4 SG/TG, 0 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-quant-matvec (dim : :fixnum := 2048)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_quant_matvec_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4QuantMatvecParams
               (ulong w_byte_off) (uint row_off) (uint N) (uint K)
               (uint dtype) (uint row_stride_bytes) (uint _pad0))
             ,@+qwen4-quant-helpers-cst+
             (kernel ,fn-name
               (((device const uchar*)             W   (buffer 0))
                ((device const float*)             x   (buffer 1))
                ((device float*)                   out (buffer 2))
                ((constant Qwen4QuantMatvecParams&) p  (buffer 3))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  sgi  simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               (const-decl uint row (+ (* (field tgid x) 4) sgi))
               (when (or (>= row (field p N)) (== (field p K) 0)) (return))
               (const-decl ulong abs_row (+ (call ulong (field p row_off)) (call ulong row)))
               (const-decl ulong rbase
                 (+ (field p w_byte_off) (* abs_row (call ulong (field p row_stride_bytes)))))
               (const-decl float val
                 (call kont_q4_dot_row_simd W rbase x (field p K) (field p dtype) lane))
               (when (== lane 0)
                 (set! (ref out (call ulong row)) val))))))
    (%qwen4-finalize "qwen4_quant_matvec_f32" fn-name dim cst)))

;;; =========================================================================
;;; 8. Fused Top-K MoE Gate + Up + SiLU (128 threads = 4 SG/TG, 0 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-moe-gate-up-silu (dim : :fixnum := 512)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_moe_gate_up_silu_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4MoeGateUpParams
               (ulong gate_byte_off) (ulong up_byte_off)
               (uint H) (uint F_e) (uint top_k)
               (uint gate_dtype) (uint up_dtype)
               (uint gate_row_stride) (uint up_row_stride) (uint _pad0))
             ,@+qwen4-act-helpers-cst+
             ,@+qwen4-quant-helpers-cst+
             (kernel ,fn-name
               (((device const uchar*)          W_gate  (buffer 0))
                ((device const uchar*)          W_up    (buffer 1))
                ((device const float*)          x       (buffer 2))
                ((device const uint*)           top_ids (buffer 3))
                ((device float*)                act_out (buffer 4))
                ((constant Qwen4MoeGateUpParams&) p     (buffer 5))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  sgi  simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               (const-decl uint k_idx (field tgid y))
               (const-decl uint j (+ (* (field tgid x) 4) sgi))
               (when (or (>= k_idx (field p top_k)) (>= j (field p F_e)) (== (field p H) 0))
                 (return))
               (const-decl uint e (ref top_ids (call ulong k_idx)))
               (const-decl ulong row (+ (* (call ulong e) (call ulong (field p F_e))) (call ulong j)))
               (const-decl ulong gbase
                 (+ (field p gate_byte_off) (* row (call ulong (field p gate_row_stride)))))
               (const-decl ulong ubase
                 (+ (field p up_byte_off) (* row (call ulong (field p up_row_stride)))))
               (const-decl float g
                 (call kont_q4_dot_row_simd W_gate gbase x (field p H) (field p gate_dtype) lane))
               (const-decl float u
                 (call kont_q4_dot_row_simd W_up ubase x (field p H) (field p up_dtype) lane))
               (when (== lane 0)
                 (set! (ref act_out (+ (* (call ulong k_idx) (call ulong (field p F_e))) (call ulong j)))
                       (* (call qwen4_silu g) u)))))))
    (%qwen4-finalize "qwen4_moe_gate_up_silu_f32" fn-name dim cst)))

;;; =========================================================================
;;; 9. Fused Top-K MoE Down-Proj + Weighted Accum (128t = 4 SG/TG, 0 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-moe-down-accum (dim : :fixnum := 2048)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_moe_down_accum_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4MoeDownParams
               (ulong down_byte_off) (uint H) (uint F_e) (uint top_k)
               (uint down_dtype) (uint down_row_stride) (uint _pad0))
             ,@+qwen4-quant-helpers-cst+
             (kernel ,fn-name
               (((device const uchar*)        W_down  (buffer 0))
                ((device const float*)        act_in  (buffer 1))
                ((device const uint*)         top_ids (buffer 2))
                ((device const float*)        top_w   (buffer 3))
                ((device float*)              out_H   (buffer 4))
                ((constant Qwen4MoeDownParams&) p     (buffer 5))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  sgi  simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               (const-decl uint i (+ (* (field tgid x) 4) sgi))
               (when (or (>= i (field p H)) (== (field p F_e) 0)) (return))
               (decl float total (f 0.0))
               (for (decl uint k_idx 0) (< k_idx (field p top_k)) (++ k_idx)
                 (const-decl uint e (ref top_ids (call ulong k_idx)))
                 (const-decl ulong row (+ (* (call ulong e) (call ulong (field p H))) (call ulong i)))
                 (const-decl ulong dbase
                   (+ (field p down_byte_off) (* row (call ulong (field p down_row_stride)))))
                 (decl (device const float*) act_k
                   (+ act_in (* (call ulong k_idx) (call ulong (field p F_e)))))
                 (const-decl float dval
                   (call kont_q4_dot_row_simd W_down dbase act_k (field p F_e) (field p down_dtype) lane))
                 (when (== lane 0)
                   (+= total (* (ref top_w (call ulong k_idx)) dval))))
               (when (== lane 0)
                 (set! (ref out_H (call ulong i)) total))))))
    (%qwen4-finalize "qwen4_moe_down_accum_f32" fn-name dim cst)))

;;; =========================================================================
;;; Suite & Single-Source Metal Shader Bundle Emitter
;;; =========================================================================

(def (stage-msl-qwen4-moe-suite) => :list
  (append
    (list
      (stage-msl-qwen4-rmsnorm-zc)
      (stage-msl-qwen4-hc-pre-mix)
      (stage-msl-qwen4-hc-post-inject)
      (stage-msl-qwen4-qsa-compress-block)
      (stage-msl-qwen4-qsa-index-score)
      (stage-msl-qwen4-ple-gather-bf16)
      (stage-msl-qwen4-quant-matvec)
      (stage-msl-qwen4-moe-gate-up-silu)
      (stage-msl-qwen4-moe-down-accum))
    (qwen4-moe-layer-tile-specs)))

(def (emit-qwen4-moe-bundle)
  (let ((ks (stage-msl-qwen4-moe-suite)))
    (c4-tile-certify-kernel-suite! "qwen4_moe" ks +qwen4-max-sram-bytes+)
    (assemble-metal-shader-bundle
      (map (lambda (k) (cons k (staged-msl-kernel-fn-name k))) ks))))
