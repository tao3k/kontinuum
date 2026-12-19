;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Scheme `gpu-dsl` CST Synthesizer for Real `OpenJev-4B`
;;; `decision_head.safetensors` Metal GPU FP16 Runtime
;;; (`kernel/tile-pipeline/features/decode-ssm-ast/openjev-head-ast.ss`, HANDWRITTEN_METAL_SHADERS == 0):
;;;   1. `kont_msl_oj_linear_f16w_0ulp`: Coalesced `float4` x `half4` matmul with
;;;      fused epilogue (bias + broadcast question add + exact FP32 GELU + residual).
;;;   2. `kont_msl_oj_layernorm_0ulp`: Exact FP32 Pre-LayerNorm (`eps=1e-5`).
;;;   3. `kont_msl_oj_mha_set_0ulp`: 8-head unpositioned bidirectional self-attention
;;;      over `K <= 20` options (`8*K` concurrent simdgroups).
;;;   4. `kont_msl_oj_bilinear_softmax_0ulp`: Folded bilinear `<c_q, opts[k]>/temp`
;;;      + stable Softmax + entropy confidence -> compact 96 B writeback.

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-oj-linear-f16w-0ulp
        stage-msl-oj-layernorm-0ulp
        stage-msl-oj-mha-set-0ulp
        stage-msl-oj-bilinear-softmax-0ulp)

(def (%oj-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

;; 1. Weight-Stationary M_TILE=4 Coalesced `float4` x `half4` Linear + Fused Epilogue
;;    Each simdgroup reads W[n, 0..Kin-1] ONCE across 4 options simultaneously using
;;    4 fixed scalar float accumulators (low reg count, zero stack spill, high occupancy).
;;    Grid: `(ceil(N/4), ceil(M/4), 1)`, TG: `(128, 1, 1)` (4 simdgroups/TG).
;;    meta = {M, N, K_in, flags}: bit0=bias, bit1=add_vec, bit2=gelu, bit3=residual
(def (stage-msl-oj-linear-f16w-0ulp) => staged-msl-kernel
  (%oj-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro "oj_linear_f16w_0ulp"
      "kont_msl_oj_linear_f16w_0ulp" 512
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        (inline-fn void oj_finish_row
          ((float acc) (uint lane) (uint row) (uint M) (uint n) (uint N)
           (uint flags) (float ep_bias) ((device float*) C))
          (when (>= row M) (return))
          (for (decl uint off 16) (> off 0) (set! off (shr off 1))
            (+= acc (call simd_shuffle_down acc off)))
          (when (== lane 0)
            (decl float v (+ acc ep_bias))
            (when (!= (bit-and flags 4) 0)
              (decl float ax (* (call fabs v) 0.7071067811865475))
              (decl float tt (/ 1.0 (+ 1.0 (* 0.3275911 ax))))
              (decl float poly (* tt (+ 0.254829592
                                        (* tt (+ -0.284496736
                                                 (* tt (+ 1.421413741
                                                          (* tt (+ -1.453152027
                                                                   (* tt 1.061405429))))))))))
              (decl float erf_v (- 1.0 (* poly (expf (- 0.0 (* ax ax))))))
              (when (< v 0.0) (set! erf_v (- 0.0 erf_v)))
              (set! v (* (* 0.5 v) (+ 1.0 erf_v))))
            (decl ulong c_idx (+ (* (call ulong row) (call ulong N)) (call ulong n)))
            (if (!= (bit-and flags 8) 0)
              ((set! (ref C c_idx) (+ (ref C c_idx) v)))
              ((set! (ref C c_idx) v)))))
        (kernel kont_msl_oj_linear_f16w_0ulp
          (((device const float*) A       (buffer 0))
           ((device const half*)  W       (buffer 1))
           ((device const float*) bias    (buffer 2))
           ((device const float*) add_vec (buffer 3))
           ((device const uint*)  meta    (buffer 4))
           ((device float*)       C       (buffer 5))
           (uint2 tgid threadgroup_position_in_grid)
           (uint  lane thread_index_in_simdgroup)
           (uint  sg   simdgroup_index_in_threadgroup))
          (decl uint M     (ref meta 0))
          (decl uint N     (ref meta 1))
          (decl uint Kin   (ref meta 2))
          (decl uint flags (ref meta 3))
          (decl uint m0    (shl (field tgid y) 2))
          (decl uint n     (+ (shl (field tgid x) 2) sg))
          (when (or (>= m0 M) (>= n N)) (return))
          (decl uint rem (- M m0))
          (decl ulong w_off (* (call ulong n) (call ulong Kin)))
          (decl ulong k_u (call ulong Kin))
          (decl ulong a0 (* (call ulong m0) k_u))
          (decl float s0 0.0) (decl float s1 0.0) (decl float s2 0.0) (decl float s3 0.0)
          (decl uint k4_end (shr Kin 2))
          (if (>= rem 4)
            ((for (decl uint k4 lane) (< k4 k4_end) (+= k4 32)
               (decl ulong idx (shl (call ulong k4) 2))
               (decl float4 wv (call float4 (deref-cast (device const half4*) (+ W (+ w_off idx)))))
               (decl ulong p (+ a0 idx))
               (+= s0 (call dot (deref-cast (device const float4*) (+ A p)) wv))
               (+= s1 (call dot (deref-cast (device const float4*) (+ A (+ p k_u))) wv))
               (+= s2 (call dot (deref-cast (device const float4*) (+ A (+ p (* k_u 2)))) wv))
               (+= s3 (call dot (deref-cast (device const float4*) (+ A (+ p (* k_u 3)))) wv))))
            ((for (decl uint k4 lane) (< k4 k4_end) (+= k4 32)
               (decl ulong idx (shl (call ulong k4) 2))
               (decl float4 wv (call float4 (deref-cast (device const half4*) (+ W (+ w_off idx)))))
               (decl ulong p (+ a0 idx))
               (+= s0 (call dot (deref-cast (device const float4*) (+ A p)) wv))
               (when (> rem 1) (+= s1 (call dot (deref-cast (device const float4*) (+ A (+ p k_u))) wv)))
               (when (> rem 2) (+= s2 (call dot (deref-cast (device const float4*) (+ A (+ p (* k_u 2)))) wv))))))
          (decl float ep_bias 0.0)
          (when (== lane 0)
            (when (!= (bit-and flags 1) 0) (+= ep_bias (ref bias n)))
            (when (!= (bit-and flags 2) 0) (+= ep_bias (ref add_vec n))))
          (call-stmt oj_finish_row s0 lane (+ m0 0) M n N flags ep_bias C)
          (call-stmt oj_finish_row s1 lane (+ m0 1) M n N flags ep_bias C)
          (call-stmt oj_finish_row s2 lane (+ m0 2) M n N flags ep_bias C)
          (call-stmt oj_finish_row s3 lane (+ m0 3) M n N flags ep_bias C)))
      #f)))

;; 2. Exact FP32 Pre-LayerNorm (`eps = 1e-5`), Grid: `(M, 1, 1)`, TG: `(32, 1, 1)`
(def (stage-msl-oj-layernorm-0ulp) => staged-msl-kernel
  (%oj-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro "oj_layernorm_0ulp"
      "kont_msl_oj_layernorm_0ulp" 512
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        (kernel kont_msl_oj_layernorm_0ulp
          (((device const float*) X    (buffer 0))
           ((device const float*) W    (buffer 1))
           ((device const float*) B    (buffer 2))
           ((device const uint*)  meta (buffer 3))
           ((device float*)       Y    (buffer 4))
           (uint tgid threadgroup_position_in_grid)
           (uint lane thread_index_in_simdgroup))
          (decl uint M (ref meta 0))
          (decl uint D (ref meta 1))
          (when (>= tgid M) (return))
          (decl ulong base (* (call ulong tgid) (call ulong D)))
          (decl float sum 0.0)
          (for (decl uint d lane) (< d D) (+= d 32)
            (+= sum (ref X (+ base d))))
          (for (decl uint off 16) (> off 0) (set! off (shr off 1))
            (+= sum (call simd_shuffle_down sum off)))
          (decl float mean (/ (call simd_broadcast sum 0) (call float D)))
          (decl float var 0.0)
          (for (decl uint d lane) (< d D) (+= d 32)
            (decl float diff (- (ref X (+ base d)) mean))
            (+= var (* diff diff)))
          (for (decl uint off 16) (> off 0) (set! off (shr off 1))
            (+= var (call simd_shuffle_down var off)))
          (decl float inv_std (call rsqrt (+ (/ (call simd_broadcast var 0) (call float D)) 1.0e-5)))
          (for (decl uint d lane) (< d D) (+= d 32)
            (decl float norm (* (- (ref X (+ base d)) mean) inv_std))
            (set! (ref Y (+ base d)) (+ (* norm (ref W d)) (ref B d))))))
      #f)))

;; 3. Exact 8-Head Unpositioned Bidirectional Self-Attention (`D=512, NH=8, HD=64`)
;;    Grid: `(NH, K, 1)`, TG: `(32, 1, 1)` — `8*K` concurrent simdgroups!
(def (stage-msl-oj-mha-set-0ulp) => staged-msl-kernel
  (%oj-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro "oj_mha_set_0ulp"
      "kont_msl_oj_mha_set_0ulp" 64
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        (kernel kont_msl_oj_mha_set_0ulp
          (((device const float*) QKV  (buffer 0))
           ((device const uint*)  meta (buffer 1))
           ((device float*)       OUT  (buffer 2))
           (uint2 tgid threadgroup_position_in_grid)
           (uint  lane thread_index_in_simdgroup))
          (tg-array float sh_sc 20)
          (decl uint K  (ref meta 0))
          (decl uint D  (ref meta 1))
          (decl uint NH (ref meta 2))
          (decl uint HD (ref meta 3))
          (decl uint hd (field tgid x))
          (decl uint i  (field tgid y))
          (when (or (>= hd NH) (>= i K) (> K 20)) (return))
          (decl float inv_sqrt_hd (/ 1.0 (call sqrt (call float HD))))
          (decl ulong stride3 (* (call ulong D) 3))
          (decl ulong qi_off (+ (* (call ulong i) stride3) (* (call ulong hd) (call ulong HD))))
          (decl float q0 (ref QKV (+ qi_off lane)))
          (decl float q1 (ref QKV (+ qi_off (+ lane 32))))
          (decl float smax -3.402823466e+38)
          (for (decl uint j 0) (< j K) (++ j)
            (decl ulong kj_off (+ (+ (* (call ulong j) stride3) (call ulong D))
                                  (* (call ulong hd) (call ulong HD))))
            (decl float dot (+ (* q0 (ref QKV (+ kj_off lane)))
                               (* q1 (ref QKV (+ kj_off (+ lane 32))))))
            (for (decl uint off 16) (> off 0) (set! off (shr off 1))
              (+= dot (call simd_shuffle_down dot off)))
            (decl float sc (* (call simd_broadcast dot 0) inv_sqrt_hd))
            (when (== lane 0) (set! (ref sh_sc j) sc))
            (set! smax (call fmax smax sc)))
          (when (== lane 0)
            (decl float den 0.0)
            (for (decl uint j 0) (< j K) (++ j)
              (decl float ex (expf (- (ref sh_sc j) smax)))
              (set! (ref sh_sc j) ex)
              (+= den ex))
            (decl float inv_d (?: (> den 0.0) (/ 1.0 den) (/ 1.0 (call float K))))
            (for (decl uint j 0) (< j K) (++ j)
              (set! (ref sh_sc j) (* (ref sh_sc j) inv_d))))
          (tg-barrier)
          (decl float v0 0.0)
          (decl float v1 0.0)
          (for (decl uint j 0) (< j K) (++ j)
            (decl float wj (ref sh_sc j))
            (decl ulong vj_off (+ (+ (* (call ulong j) stride3) (* (call ulong D) 2))
                                  (* (call ulong hd) (call ulong HD))))
            (+= v0 (* wj (ref QKV (+ vj_off lane))))
            (+= v1 (* wj (ref QKV (+ vj_off (+ lane 32))))))
          (decl ulong out_off (+ (* (call ulong i) (call ulong D)) (* (call ulong hd) (call ulong HD))))
          (set! (ref OUT (+ out_off lane)) v0)
          (set! (ref OUT (+ out_off (+ lane 32))) v1)))
      #f)))

;; 4. Folded Bilinear `<c_q, opts[k]> / temp` + Stable Softmax -> 96 B compact writeback
;;    Grid: `(1, 1, 1)`, TG: `(32 * K, 1, 1)`
(def (stage-msl-oj-bilinear-softmax-0ulp) => staged-msl-kernel
  (%oj-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro "oj_bilinear_softmax_0ulp"
      "kont_msl_oj_bilinear_softmax_0ulp" 512
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        (kernel kont_msl_oj_bilinear_softmax_0ulp
          (((device const float*) cq        (buffer 0))
           ((device const float*) opts      (buffer 1))
           ((device const float*) inv_temp  (buffer 2))
           ((device const uint*)  meta      (buffer 3))
           ((device float*)       out_probs (buffer 4))
           ((device uint*)        out_meta  (buffer 5))
           (uint lane thread_index_in_simdgroup)
           (uint sg   simdgroup_index_in_threadgroup))
          (tg-array float sh_logits 20)
          (decl uint K (ref meta 0))
          (decl uint D (ref meta 1))
          (decl float it (ref inv_temp 0))
          (when (or (< K 2) (> K 20) (== D 0)) (return))
          (when (< sg K)
            (decl ulong base (* (call ulong sg) (call ulong D)))
            (decl float acc 0.0)
            (for (decl uint d lane) (< d D) (+= d 32)
              (+= acc (* (ref cq d) (ref opts (+ base d)))))
            (for (decl uint off 16) (> off 0) (set! off (shr off 1))
              (+= acc (call simd_shuffle_down acc off)))
            (when (== lane 0)
              (set! (ref sh_logits sg) (* acc it))))
          (tg-barrier)
          (when (and (== sg 0) (== lane 0))
            (decl float max_l -3.402823466e+38)
            (for (decl uint i 0) (< i K) (++ i)
              (set! max_l (call fmax max_l (ref sh_logits i))))
            (decl float sum_e 0.0)
            (for (decl uint i 0) (< i K) (++ i)
              (decl float ex (expf (- (ref sh_logits i) max_l)))
              (set! (ref sh_logits i) ex)
              (+= sum_e ex))
            (decl float inv_s (?: (> sum_e 0.0) (/ 1.0 sum_e) (/ 1.0 (call float K))))
            (decl float ent 0.0)
            (decl uint best_s 0)
            (decl float best_p -1.0)
            (for (decl uint i 0) (< i 20) (++ i)
              (if (< i K)
                ((decl float pr (* (ref sh_logits i) inv_s))
                 (set! (ref out_probs i) pr)
                 (when (> pr 1.0e-7)
                   (set! ent (- ent (* pr (call log pr)))))
                 (when (> pr best_p)
                   (set! best_p pr)
                   (set! best_s i)))
                ((set! (ref out_probs i) 0.0))))
            (decl float max_e (call log (call float K)))
            (decl float conf (?: (> max_e 0.0) (- 1.0 (/ ent max_e)) 1.0))
            (set! conf (call fmax 0.0 (call fmin 1.0 conf)))
            (set! (ref out_probs 20) conf)
            (set! (ref out_meta 0) best_s)
            (set! (ref out_meta 1) K)
            (set! (ref out_meta 2) 1))))
      #f)))
