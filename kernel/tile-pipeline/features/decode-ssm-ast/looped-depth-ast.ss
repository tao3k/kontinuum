;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Looped Recurrent Latent Depth Kernels
;;; (`kernel/tile-pipeline/features/decode-ssm-ast/looped-depth-ast.ss`, ADR-0071 Pillar III Wave 2):
;;;   Migrates ALL 10 remaining hand-written Looped Recurrent-Depth 0-ULP Metal
;;;   kernels from `csrc/backends/metal/shaders_looped_depth.h` (796L) into
;;;   validated `gpu-dsl-unit` CSTs so the entire 18-kernel `shaders_looped_depth`
;;;   family is single-source build-time generated (`shadow_handwritten_count == 0`):
;;;     1. `kont_msl_looped_copy_f32`
;;;     2. `kont_msl_looped_matvec_f32_0ulp`             (parametric seq matvec, bf16?=#f)
;;;     3. `kont_msl_looped_matvec_kpar_f32_0ulp`        (parametric kpar matvec, bf16?=#f)
;;;     4. `kont_msl_looped_matvec_bf16_0ulp`            (parametric seq matvec, bf16?=#t)
;;;     5. `kont_msl_looped_matvec_kpar_bf16_gated_0ulp` (parametric kpar matvec, bf16?=#t)
;;;     6. `kont_msl_looped_ws_prep_0ulp`
;;;     7. `kont_msl_looped_ws_combine_0ulp`
;;;     8. `kont_msl_looped_mixer_prep_0ulp`
;;;     9. `kont_msl_looped_mixer_combine_0ulp`
;;;    10. `kont_msl_looped_cd_hidden_0ulp`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-looped-copy-f32
        stage-msl-looped-matvec-seq
        stage-msl-looped-matvec-kpar
        stage-msl-looped-ws-prep
        stage-msl-looped-ws-combine
        stage-msl-looped-mixer-prep
        stage-msl-looped-mixer-combine
        stage-msl-looped-cd-hidden)

(def (%ld-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%ld-finalize op fn-name dim helpers params body)
  (%ld-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,@helpers
        (kernel ,fn-name ,params ,@body))
      #f)))

(def +loop-matvec-params-cst+
  (car (gpu-dsl-stmts #f
         (struct LoopMatvecParams (uint B) (uint N) (uint K) (uint add_mode)))))

(def +loop-matvec-bf16-params-cst+
  (car (gpu-dsl-stmts #f
         (struct LoopMatvecBf16Params
           (uint B) (uint N) (uint K) (uint add_mode)
           (uint has_gate) (uint _pad0) (uint _pad1) (uint _pad2)))))

(def +loop-ws-params-cst+
  (car (gpu-dsl-stmts #f
         (struct LoopWsParams (uint B) (uint H) (uint has_delta) (uint _pad)))))

(def +loop-cd-params-cst+
  (car (gpu-dsl-stmts #f
         (struct LoopCdParams (uint B) (uint H) (float omega) (uint rms_match)))))

(def +bf16-to-f32-helper-cst+
  (gpu-dsl-inline #f float kont_msl_bf16_to_f32 ((ushort h))
    (return (call-t as_type (float) (shl (call uint h) 16)))))

;;; 1. Zero-sync GPU hidden-state copy
(def (stage-msl-looped-copy-f32 (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ld-finalize "looped_copy_f32" "kont_ast_looped_copy_f32" dim '()
    '(((device const float*) src (buffer 0))
      ((device float*) dst (buffer 1))
      ((constant uint&) count (buffer 2))
      (uint gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (when (< gid count)
        (set! (ref dst gid) (ref src gid))))))

;;; 2 & 4. Parametric 0-ULP Sequential TG-cached `sA[256]` Matvec (`bf16? = #f / #t`)
(def (stage-msl-looped-matvec-seq (bf16? : :boolean) (dim : :fixnum := 5120)) => staged-msl-kernel
  (let* ((op-name (if bf16? "looped_matvec_bf16_0ulp" "looped_matvec_f32_0ulp"))
         (fn-name (if bf16? "kont_ast_looped_matvec_bf16_0ulp" "kont_ast_looped_matvec_f32_0ulp"))
         (helpers (if bf16?
                    (list +loop-matvec-bf16-params-cst+ +bf16-to-f32-helper-cst+)
                    (list +loop-matvec-params-cst+)))
         (params  (if bf16?
                    '(((device const float*) A (buffer 0))
                      ((device const ushort*) W (buffer 1))
                      ((device float*) C (buffer 2))
                      ((constant LoopMatvecBf16Params&) p (buffer 3))
                      ((constant float*) gate_scale (buffer 4))
                      (uint2 gid thread_position_in_grid)
                      (uint tid thread_index_in_threadgroup)
                      (uint2 tgdim threads_per_threadgroup))
                    '(((device const float*) A (buffer 0))
                      ((device const float*) W (buffer 1))
                      ((device float*) C (buffer 2))
                      ((constant LoopMatvecParams&) p (buffer 3))
                      (uint2 gid thread_position_in_grid)
                      (uint tid thread_index_in_threadgroup)
                      (uint2 tgdim threads_per_threadgroup))))
         (wrow-and-loop
           (if bf16?
             (gpu-dsl-stmts #f
               (decl (device const ushort*) wrow (+ W (* (call ulong n) (call ulong (field p K)))))
               (decl float acc 0.0)
               (if (and (== (bit-and (field p K) 3) 0) (<= (field p K) 256))
                 ((decl uint k4 (shr (field p K) 2))
                  (decl (device const ushort4*) w4 (cast (device const ushort4*) wrow))
                  (decl (threadgroup float4*) a4 (cast (threadgroup float4*) sA))
                  (for (decl uint i 0) (< i k4) (+= i 1)
                    (decl float4 av (ref a4 i))
                    (decl float4 wv (call-t as_type (float4) (shl (call uint4 (ref w4 i)) 16)))
                    (set! acc (+ acc (* (field av x) (field wv x))))
                    (set! acc (+ acc (* (field av y) (field wv y))))
                    (set! acc (+ acc (* (field av z) (field wv z))))
                    (set! acc (+ acc (* (field av w) (field wv w))))))
                 ((for (decl uint k 0) (< k (field p K)) (+= k 1)
                    (set! acc (+ acc (* (?: (< k 256) (ref sA k) (ref arow k))
                                        (call kont_msl_bf16_to_f32 (ref wrow k))))))))
               (when (!= (field p has_gate) 0)
                 (set! acc (* acc (ref gate_scale n)))))
             (gpu-dsl-stmts #f
               (decl (device const float*) wrow (+ W (* (call ulong n) (call ulong (field p K)))))
               (decl float acc 0.0)
               (if (and (== (bit-and (field p K) 3) 0) (<= (field p K) 256))
                 ((decl uint k4 (shr (field p K) 2))
                  (decl (device const float4*) w4 (cast (device const float4*) wrow))
                  (decl (threadgroup float4*) a4 (cast (threadgroup float4*) sA))
                  (for (decl uint i 0) (< i k4) (+= i 1)
                    (decl float4 av (ref a4 i))
                    (decl float4 wv (ref w4 i))
                    (set! acc (+ acc (* (field av x) (field wv x))))
                    (set! acc (+ acc (* (field av y) (field wv y))))
                    (set! acc (+ acc (* (field av z) (field wv z))))
                    (set! acc (+ acc (* (field av w) (field wv w))))))
                 ((for (decl uint k 0) (< k (field p K)) (+= k 1)
                    (+= acc (* (?: (< k 256) (ref sA k) (ref arow k)) (ref wrow k))))))))))
    (%ld-finalize op-name fn-name dim helpers params
      (gpu-dsl-stmts #f
        (decl uint b (field gid y))
        (decl uint n (field gid x))
        (when (or (>= b (field p B)) (>= n (field p N))) (return))
        (decl (device const float*) arow (+ A (* (call ulong b) (call ulong (field p K)))))
        (tg-array float sA 256)
        (decl uint k_cache (?: (< (field p K) 256) (field p K) 256))
        (for (decl uint k tid) (< k k_cache) (+= k (field tgdim x))
          (set! (ref sA k) (ref arow k)))
        (tg-barrier)
        ,@wrow-and-loop
        (decl ulong idx (+ (* (call ulong b) (call ulong (field p N))) (call ulong n)))
        (if (!= (field p add_mode) 0)
          ((+= (ref C idx) acc))
          ((set! (ref C idx) acc)))))))

;;; 3 & 5. Parametric 128-thread K-Parallel Coalesced 0-ULP Matvec (`bf16? = #f / #t`)
(def (stage-msl-looped-matvec-kpar (bf16? : :boolean) (dim : :fixnum := 5120)) => staged-msl-kernel
  (let* ((op-name (if bf16? "looped_matvec_kpar_bf16_gated_0ulp" "looped_matvec_kpar_f32_0ulp"))
         (fn-name (if bf16? "kont_ast_looped_matvec_kpar_bf16_gated_0ulp" "kont_ast_looped_matvec_kpar_f32_0ulp"))
         (helpers (if bf16?
                    (list +loop-matvec-bf16-params-cst+ +bf16-to-f32-helper-cst+)
                    (list +loop-matvec-params-cst+)))
         (params  (if bf16?
                    '(((device const float*) A (buffer 0))
                      ((device const ushort*) W (buffer 1))
                      ((device float*) C (buffer 2))
                      ((constant LoopMatvecBf16Params&) p (buffer 3))
                      ((constant float*) gate_scale (buffer 4))
                      (uint2 tgid threadgroup_position_in_grid)
                      (uint tid thread_index_in_threadgroup)
                      (uint sg simdgroup_index_in_threadgroup)
                      (uint lane thread_index_in_simdgroup))
                    '(((device const float*) A (buffer 0))
                      ((device const float*) W (buffer 1))
                      ((device float*) C (buffer 2))
                      ((constant LoopMatvecParams&) p (buffer 3))
                      (uint2 tgid threadgroup_position_in_grid)
                      (uint tid thread_index_in_threadgroup)
                      (uint sg simdgroup_index_in_threadgroup)
                      (uint lane thread_index_in_simdgroup))))
         (wrow-and-loop
           (if bf16?
             (gpu-dsl-stmts #f
               (decl (device const ushort*) wrow (+ W (* (call ulong n) (call ulong (field p K)))))
               (decl float acc 0.0)
               (if (== (bit-and (field p K) 3) 0)
                 ((decl uint k4 (shr (field p K) 2))
                  (decl (device const float4*) a4 (cast (device const float4*) arow))
                  (decl (device const ushort4*) w4 (cast (device const ushort4*) wrow))
                  (for (decl uint k tid) (< k k4) (+= k 128)
                    (decl float4 wf (call-t as_type (float4) (shl (call uint4 (ref w4 k)) 16)))
                    (decl float4 pr (* (ref a4 k) wf))
                    (set! acc (+ acc (+ (+ (field pr x) (field pr y)) (+ (field pr z) (field pr w)))))))
                 ((for (decl uint k tid) (< k (field p K)) (+= k 128)
                    (set! acc (+ acc (* (ref arow k) (call kont_msl_bf16_to_f32 (ref wrow k)))))))))
             (gpu-dsl-stmts #f
               (decl (device const float*) wrow (+ W (* (call ulong n) (call ulong (field p K)))))
               (decl float acc 0.0)
               (if (== (bit-and (field p K) 3) 0)
                 ((decl uint k4 (shr (field p K) 2))
                  (decl (device const float4*) a4 (cast (device const float4*) arow))
                  (decl (device const float4*) w4 (cast (device const float4*) wrow))
                  (for (decl uint k tid) (< k k4) (+= k 128)
                    (decl float4 pr (* (ref a4 k) (ref w4 k)))
                    (set! acc (+ acc (+ (+ (field pr x) (field pr y)) (+ (field pr z) (field pr w)))))))
                 ((for (decl uint k tid) (< k (field p K)) (+= k 128)
                    (set! acc (+ acc (* (ref arow k) (ref wrow k))))))))))
         (gate-stmts
           (if bf16?
             (gpu-dsl-stmts #f
               (when (!= (field p has_gate) 0)
                 (set! total (* total (ref gate_scale n)))))
             '())))
    (%ld-finalize op-name fn-name dim helpers params
      (gpu-dsl-stmts #f
        (decl uint n (field tgid x))
        (decl uint b (field tgid y))
        (when (or (>= n (field p N)) (>= b (field p B))) (return))
        (decl (device const float*) arow (+ A (* (call ulong b) (call ulong (field p K)))))
        ,@wrow-and-loop
        (set! acc (+ acc (call simd_shuffle_xor acc 16)))
        (set! acc (+ acc (call simd_shuffle_xor acc 8)))
        (set! acc (+ acc (call simd_shuffle_xor acc 4)))
        (set! acc (+ acc (call simd_shuffle_xor acc 2)))
        (set! acc (+ acc (call simd_shuffle_xor acc 1)))
        (tg-array float sh 4)
        (when (== lane 0) (set! (ref sh sg) acc))
        (tg-barrier)
        (when (== tid 0)
          (decl float total (+ (+ (ref sh 0) (ref sh 1)) (+ (ref sh 2) (ref sh 3))))
          ,@gate-stmts
          (decl ulong idx (+ (* (call ulong b) (call ulong (field p N))) (call ulong n)))
          (if (!= (field p add_mode) 0)
            ((+= (ref C idx) total))
            ((set! (ref C idx) total))))))))

;;; 6. WorkspaceEntry Dual-RMSNorm Prep + Ratio Scale + [ns, na] Concat
(def (stage-msl-looped-ws-prep (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ld-finalize "looped_ws_prep_0ulp" "kont_ast_looped_ws_prep_0ulp" dim
    (list +loop-ws-params-cst+)
    '(((device const float*) anchor (buffer 0))
      ((device const float*) s_prev (buffer 1))
      ((device const float*) norm_s (buffer 2))
      ((device const float*) norm_a (buffer 3))
      ((device float*) cat_2h (buffer 4))
      ((device float*) scales (buffer 5))
      ((constant LoopWsParams&) p (buffer 6))
      (uint b threadgroup_position_in_grid)
      (uint tid thread_position_in_threadgroup)
      (uint tg_size threads_per_threadgroup)
      (uint sg simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (when (>= b (field p B)) (return))
      (tg-array float sh_s 8)
      (tg-array float sh_a 8)
      (const-decl uint n_sg (shr (+ tg_size 31) 5))
      (decl (device const float*) ab (+ anchor (* (call ulong b) (call ulong (field p H)))))
      (decl (device const float*) sb (+ s_prev (* (call ulong b) (call ulong (field p H)))))
      (decl (device float*) ns (+ cat_2h (* (call ulong b) (call ulong (* 2 (field p H))))))
      (decl (device float*) na (+ ns (field p H)))
      (decl float ps 0.0)
      (decl float pa 0.0)
      (for (decl uint i tid) (< i (field p H)) (+= i tg_size)
        (decl float sv (ref sb i))
        (decl float av (ref ab i))
        (+= ps (* sv sv))
        (+= pa (* av av)))
      (set! ps (call simd_sum ps))
      (set! pa (call simd_sum pa))
      (when (== lane 0)
        (set! (ref sh_s sg) ps)
        (set! (ref sh_a sg) pa))
      (tg-barrier)
      (decl float ss_s 0.0)
      (decl float ss_a 0.0)
      (for (decl uint s 0) (< s n_sg) (+= s 1)
        (+= ss_s (ref sh_s s))
        (+= ss_a (ref sh_a s)))
      (decl float inv_s (/ 1.0 (call sqrt (+ (/ ss_s (call float (field p H))) 1e-5))))
      (decl float inv_a (/ 1.0 (call sqrt (+ (/ ss_a (call float (field p H))) 1e-5))))
      (decl float pns 0.0)
      (for (decl uint i tid) (< i (field p H)) (+= i tg_size)
        (decl float nsv (* (* (ref sb i) inv_s) (ref norm_s i)))
        (set! (ref ns i) nsv)
        (set! (ref na i) (* (* (ref ab i) inv_a) (ref norm_a i)))
        (+= pns (* nsv nsv)))
      (set! pns (call simd_sum pns))
      (tg-barrier)
      (when (== lane 0) (set! (ref sh_s sg) pns))
      (tg-barrier)
      (when (== tid 0)
        (decl float ss_ns 0.0)
        (for (decl uint s 0) (< s n_sg) (+= s 1) (+= ss_ns (ref sh_s s)))
        (decl float ref_rms (call sqrt (+ (/ ss_a (call float (field p H))) 1e-6)))
        (decl float src_rms (call sqrt (+ (/ ss_ns (call float (field p H))) 1e-6)))
        (set! (ref scales b) (/ ref_rms src_rms))))))

;;; 7. WorkspaceEntry Gated Interpolation + Low-Rank Delta
(def (stage-msl-looped-ws-combine (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ld-finalize "looped_ws_combine_0ulp" "kont_ast_looped_ws_combine_0ulp" dim
    (list +loop-ws-params-cst+)
    '(((device const float*) anchor (buffer 0))
      ((device const float*) cat_2h (buffer 1))
      ((device const float*) scales (buffer 2))
      ((device const float*) delta (buffer 3))
      ((device const float*) gs_eff (buffer 4))
      ((device const float*) gm_eff (buffer 5))
      ((device float*) out_x (buffer 6))
      ((constant LoopWsParams&) p (buffer 7))
      (uint2 gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (decl uint i (field gid x))
      (decl uint b (field gid y))
      (when (or (>= i (field p H)) (>= b (field p B))) (return))
      (decl ulong idx (+ (* (call ulong b) (call ulong (field p H))) (call ulong i)))
      (decl float a (ref anchor idx))
      (decl float ns (ref cat_2h (+ (* (call ulong b) (call ulong (* 2 (field p H)))) (call ulong i))))
      (decl float sh (* ns (ref scales b)))
      (decl float d (?: (!= (field p has_delta) 0) (* (ref gm_eff i) (ref delta idx)) 0.0))
      (set! (ref out_x idx) (+ (+ a (* (ref gs_eff i) (- sh a))) d)))))

;;; 8. CrossPassMixer RMSNorm Prep
(def (stage-msl-looped-mixer-prep (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ld-finalize "looped_mixer_prep_0ulp" "kont_ast_looped_mixer_prep_0ulp" dim
    (list +loop-ws-params-cst+)
    '(((device const float*) m_prev (buffer 0))
      ((device const float*) norm_w (buffer 1))
      ((device float*) u_out (buffer 2))
      ((constant LoopWsParams&) p (buffer 3))
      (uint b threadgroup_position_in_grid)
      (uint tid thread_position_in_threadgroup)
      (uint tg_size threads_per_threadgroup)
      (uint sg simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (when (>= b (field p B)) (return))
      (tg-array float sh 8)
      (const-decl uint n_sg (shr (+ tg_size 31) 5))
      (decl (device const float*) mb (+ m_prev (* (call ulong b) (call ulong (field p H)))))
      (decl (device float*) ub (+ u_out (* (call ulong b) (call ulong (field p H)))))
      (decl float acc 0.0)
      (for (decl uint i tid) (< i (field p H)) (+= i tg_size)
        (decl float v (ref mb i))
        (+= acc (* v v)))
      (set! acc (call simd_sum acc))
      (when (== lane 0) (set! (ref sh sg) acc))
      (tg-barrier)
      (decl float ssq 0.0)
      (for (decl uint s 0) (< s n_sg) (+= s 1) (+= ssq (ref sh s)))
      (decl float inv (/ 1.0 (call sqrt (+ (/ ssq (call float (field p H))) 1e-5))))
      (for (decl uint i tid) (< i (field p H)) (+= i tg_size)
        (set! (ref ub i) (* (* (ref mb i) inv) (ref norm_w i)))))))

;;; 9. CrossPassMixer Combine `x * (1 + dk) + g_eff * delta`
(def (stage-msl-looped-mixer-combine (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ld-finalize "looped_mixer_combine_0ulp" "kont_ast_looped_mixer_combine_0ulp" dim
    (list +loop-ws-params-cst+)
    '(((device float*) x_inout (buffer 0))
      ((device const float*) delta (buffer 1))
      ((device const float*) one_plus_dk (buffer 2))
      ((device const float*) g_eff (buffer 3))
      ((constant LoopWsParams&) p (buffer 4))
      (uint2 gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (decl uint i (field gid x))
      (decl uint b (field gid y))
      (when (or (>= i (field p H)) (>= b (field p B))) (return))
      (decl ulong idx (+ (* (call ulong b) (call ulong (field p H))) (call ulong i)))
      (decl float d (?: (!= (field p has_delta) 0) (* (ref g_eff i) (ref delta idx)) 0.0))
      (set! (ref x_inout idx) (+ (* (ref x_inout idx) (ref one_plus_dk i)) d)))))

;;; 10. LoopCD-Hidden Contrastive Exit + Ratio-Preserving RMS Match
(def (stage-msl-looped-cd-hidden (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ld-finalize "looped_cd_hidden_0ulp" "kont_ast_looped_cd_hidden_0ulp" dim
    (list +loop-cd-params-cst+)
    '(((device const float*) s_final (buffer 0))
      ((device const float*) s_ref (buffer 1))
      ((device float*) out_x (buffer 2))
      ((constant LoopCdParams&) p (buffer 3))
      (uint b threadgroup_position_in_grid)
      (uint tid thread_position_in_threadgroup)
      (uint tg_size threads_per_threadgroup)
      (uint sg simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (when (>= b (field p B)) (return))
      (decl (device const float*) sf (+ s_final (* (call ulong b) (call ulong (field p H)))))
      (decl (device const float*) sr (+ s_ref (* (call ulong b) (call ulong (field p H)))))
      (decl (device float*) ob (+ out_x (* (call ulong b) (call ulong (field p H)))))
      (decl float psf 0.0)
      (decl float pob 0.0)
      (for (decl uint i tid) (< i (field p H)) (+= i tg_size)
        (decl float fv (ref sf i))
        (decl float ov (+ fv (* (field p omega) (- fv (ref sr i)))))
        (set! (ref ob i) ov)
        (when (!= (field p rms_match) 0)
          (+= psf (* fv fv))
          (+= pob (* ov ov))))
      (when (== (field p rms_match) 0) (return))
      (tg-array float sh_f 8)
      (tg-array float sh_o 8)
      (const-decl uint n_sg (shr (+ tg_size 31) 5))
      (set! psf (call simd_sum psf))
      (set! pob (call simd_sum pob))
      (when (== lane 0)
        (set! (ref sh_f sg) psf)
        (set! (ref sh_o sg) pob))
      (tg-barrier)
      (decl float ss_sf 0.0)
      (decl float ss_ob 0.0)
      (for (decl uint s 0) (< s n_sg) (+= s 1)
        (+= ss_sf (ref sh_f s))
        (+= ss_ob (ref sh_o s)))
      (decl float sc (/ (call sqrt (+ (/ ss_sf (call float (field p H))) 1e-6))
                        (call sqrt (+ (/ ss_ob (call float (field p H))) 1e-6))))
      (for (decl uint i tid) (< i (field p H)) (+= i tg_size)
        (set! (ref ob i) (* (ref ob i) sc))))))
