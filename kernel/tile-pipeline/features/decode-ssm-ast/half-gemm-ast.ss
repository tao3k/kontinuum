;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Cross-Kernel 0-ULP FP16 AMX GEMM & Sparse/Vec4
;;; LM-Head Metal Kernels (`kernel/tile-pipeline/features/decode-ssm-ast/half-gemm-ast.ss`):
;;;   Replaces `csrc/backends/metal/shaders_f16_gemm.h` (610L, 10 kernels) —
;;;   concatenated in `metal_runtime.m` (`omit-std-header? = #t`); defines
;;;   `SparseLmHeadParams` and eliminates C++ 2D array-reference helpers via
;;;   compile-time hygienic `gpu-dsl-stmts` combinators.
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core)

(export +sparse-lm-head-params-cst+
        +f16-gemm-helpers-cst+
        +f16-lm-head-helpers-cst+
        stage-msl-gemm-f16-0ulp-8x32
        stage-msl-gemm-f16-0ulp-8x64
        stage-msl-gemm-f16-0ulp-16x64
        stage-msl-gemm-f16-0ulp-32x64
        stage-msl-gemm-f16-0ulp-64x64-dirA
        stage-msl-gemm-f16-0ulp-64x64
        stage-msl-lm-head-sparse-f16
        stage-msl-lm-head-sparse-q4
        stage-msl-lm-head-f16-vec4-0ulp
        stage-msl-lm-head-f16-vec4-b4-0ulp
        emit-f16-gemm-kernels)

(def (%f16-finalize op fn-name dim helpers params body) => staged-msl-kernel
  (let* ((cst  (gpu-dsl-unit msl #f
                 (include <metal_stdlib>)
                 (using metal)
                 ,@helpers
                 (kernel ,fn-name ,params ,@body)))
         (_    (c-tree-validate! cst))
         (sram (c-tree-static-sram-bytes cst))
         (_    (when (fx> sram 32768)
                 (error "f16-gemm CST exceeded SRAM ceiling" fn-name sram)))
         (src  (c-tree->string cst))
         (dig  (number->string (msl-string-fnv64 src) 16)))
    (make-staged-msl-kernel
      op fn-name dim sram dig
      (string-append fn-name "-" dig)
      src (list 'c-unit cst) #t)))

;;; =========================================================================
;;; 1. Parameter Structs & Inline Helpers
;;; =========================================================================

(def +sparse-lm-head-params-cst+
  (car (gpu-dsl-stmts #f
         (struct SparseLmHeadParams
           (ulong qs_offset_bytes) (uint B) (uint K) (uint max_cands) (uint _pad)))))

(def +f16-gemm-helpers-cst+
  (list
    (gpu-dsl-inline #f void kont_f16_load_a4
      (((threadgroup float*) dst) ((device const float*) A)
       (uint bg) (uint B) (uint k_base) (uint c0) (uint K))
      (if (and (< bg B) (< (+ k_base c0 3) K))
        ((set! (deref-cast (threadgroup float4*) dst)
               (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong K)) (call ulong (+ k_base c0))))))
        ((for (decl uint j 0) (< j 4) (++ j)
           (set! (ref dst j)
                 (?: (and (< bg B) (< (+ k_base c0 j) K))
                     (ref A (+ (* (call ulong bg) (call ulong K)) (call ulong (+ k_base c0 j))))
                     0.0))))))

    (gpu-dsl-inline #f void kont_f16_load_w4
      (((threadgroup float*) dst) ((device const half*) W)
       (uint ng) (uint N) (uint k_base) (uint c0) (uint K))
      (if (and (< ng N) (< (+ k_base c0 3) K))
        ((set! (deref-cast (threadgroup float4*) dst)
               (call float4 (deref-cast (device const half4*) (+ W (* (call ulong ng) (call ulong K)) (call ulong (+ k_base c0)))))))
        ((for (decl uint j 0) (< j 4) (++ j)
           (set! (ref dst j)
                 (?: (and (< ng N) (< (+ k_base c0 j) K))
                     (call float (ref W (+ (* (call ulong ng) (call ulong K)) (call ulong (+ k_base c0 j)))))
                     0.0))))))))

(def +f16-lm-head-helpers-cst+
  (list
    (gpu-dsl-inline #f float kont_f16_simd_sum_down ((float acc))
      (set! acc (+ acc (call simd_shuffle_down acc 16)))
      (set! acc (+ acc (call simd_shuffle_down acc 8)))
      (set! acc (+ acc (call simd_shuffle_down acc 4)))
      (set! acc (+ acc (call simd_shuffle_down acc 2)))
      (set! acc (+ acc (call simd_shuffle_down acc 1)))
      (return acc))

    (gpu-dsl-inline #f void kont_sparse_lm_head_finish_tg
      ((bool found) (float best_v) (int best_i)
       ((threadgroup float*) s_val) ((threadgroup int*) s_idx)
       ((device int*) out_tokens) (uint b) (uint tid) (uint sg) (uint lane))
      (when (== lane 0)
        (set! (ref s_val sg) (?: found best_v (neg FLT_MAX)))
        (set! (ref s_idx sg) (?: found best_i (int 2147483647))))
      (tg-barrier)
      (when (== tid 0)
        (decl float gv (neg FLT_MAX))
        (decl int gi (int 2147483647))
        (for (decl uint s 0) (< s 8) (++ s)
          (when (and (!= (ref s_idx s) (int 2147483647))
                     (or (== gi (int 2147483647))
                         (> (ref s_val s) gv)
                         (and (== (ref s_val s) gv) (< (ref s_idx s) gi))))
            (set! gv (ref s_val s))
            (set! gi (ref s_idx s))))
        (set! (ref out_tokens b) (?: (== gi (int 2147483647)) (int 0) gi))))))

;;; =========================================================================
;;; 2. Scheme 2x4 AMX Combinators (Zero C++ Array-Reference Boilerplate)
;;; =========================================================================

(def +f16-gemm-sig+
  '(((device const float*) A (buffer 0))
    ((device const half*) W (buffer 1))
    ((device float*) C (buffer 2))
    ((constant GemmParams&) p (buffer 3))
    (uint2 tgid threadgroup_position_in_grid)
    (uint tid thread_index_in_threadgroup)
    (uint sg simdgroup_index_in_threadgroup)))

(def (%f16-mma-2x4-stmts)
  (gpu-dsl-stmts #f
    (decl simdgroup_float8x8 w0)
    (decl simdgroup_float8x8 w1)
    (decl simdgroup_float8x8 w2)
    (decl simdgroup_float8x8 w3)
    (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks))  36 (call ulong2 0 0) true)
    (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks))  36 (call ulong2 0 0) true)
    (call-stmt simdgroup_load w2 (addr (ref2 sW (+ sg_n 16) ks)) 36 (call ulong2 0 0) true)
    (call-stmt simdgroup_load w3 (addr (ref2 sW (+ sg_n 24) ks)) 36 (call ulong2 0 0) true)
    (call-stmt simdgroup_multiply_accumulate (ref c 0) a0 w0 (ref c 0))
    (call-stmt simdgroup_multiply_accumulate (ref c 1) a0 w1 (ref c 1))
    (call-stmt simdgroup_multiply_accumulate (ref c 2) a0 w2 (ref c 2))
    (call-stmt simdgroup_multiply_accumulate (ref c 3) a0 w3 (ref c 3))
    (call-stmt simdgroup_multiply_accumulate (ref c 4) a1 w0 (ref c 4))
    (call-stmt simdgroup_multiply_accumulate (ref c 5) a1 w1 (ref c 5))
    (call-stmt simdgroup_multiply_accumulate (ref c 6) a1 w2 (ref c 6))
    (call-stmt simdgroup_multiply_accumulate (ref c 7) a1 w3 (ref c 7))))

(def (%f16-store-2x4-dev-stmts)
  (gpu-dsl-stmts #f
    (unroll-for mi 2
      (unroll-for ni 4
        (call-stmt simdgroup_store (ref c (+ (* mi 4) ni))
                   (+ C (* (call ulong (+ b0 sg_m (* mi 8))) (call ulong (field p N)))
                      (call ulong (+ n0 sg_n (* ni 8))))
                   (call ulong (field p N)))))))

(def (%f16-store-2x4-tg-stmts dst-expr col-expr (stride : :fixnum))
  (gpu-dsl-stmts #f
    (unroll-for mi 2
      (unroll-for ni 4
        (call-stmt simdgroup_store (ref c (+ (* mi 4) ni))
                   (+ ,dst-expr (* (+ sg_m (* mi 8)) (u ,stride)) ,col-expr (* ni 8))
                   (u ,stride))))))

;;; =========================================================================
;;; 3. Cross-Kernel 0-ULP FP16-Weight x FP32-Activation AMX GEMM Family
;;; =========================================================================

(def (stage-msl-gemm-f16-0ulp-8x32 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "gemm_f16_0ulp_8x32" "kont_msl_gemm_f16_0ulp_8x32" dim
    +f16-gemm-helpers-cst+ +f16-gemm-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 8))
      (decl uint n0 (* (field tgid x) 32))
      (tg-array2 float sA 8 68)
      (tg-array2 float sW 32 68)
      (decl simdgroup_float8x8 acc (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl uint sg_n (* sg 8))
      (decl uint r_a (shr tid 4))
      (decl uint ca0 (shl (bit-and tid 15) 2))
      (decl uint bg (+ b0 r_a))
      (decl bool valid_a (< bg (field p B)))
      (when (== valid_a false)
        (set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_a ca0))) (call float4 0.0)))
      (decl uint r_w (shr tid 2))
      (decl uint cw0 (shl (bit-and tid 3) 4))
      (decl uint ng (+ n0 r_w))
      (decl bool valid_w (< ng (field p N)))
      (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 64)
        (when valid_a
          (call-stmt kont_f16_load_a4 (addr (ref2 sA r_a ca0)) A bg (field p B) k_base ca0 (field p K)))
        (if (and valid_w (< (+ k_base cw0 15) (field p K)))
          ((decl (device const half*) wp (+ W (* (call ulong ng) (call ulong (field p K))) (call ulong (+ k_base cw0))))
           (set! (deref-cast (threadgroup float4*) (addr (ref2 sW r_w (+ cw0 0))))  (call float4 (deref-cast (device const half4*) (+ wp 0))))
           (set! (deref-cast (threadgroup float4*) (addr (ref2 sW r_w (+ cw0 4))))  (call float4 (deref-cast (device const half4*) (+ wp 4))))
           (set! (deref-cast (threadgroup float4*) (addr (ref2 sW r_w (+ cw0 8))))  (call float4 (deref-cast (device const half4*) (+ wp 8))))
           (set! (deref-cast (threadgroup float4*) (addr (ref2 sW r_w (+ cw0 12)))) (call float4 (deref-cast (device const half4*) (+ wp 12)))))
          ((for (decl uint j 0) (< j 16) (++ j)
             (set! (ref2 sW r_w (+ cw0 j))
                   (?: (and valid_w (< (+ k_base cw0 j) (field p K)))
                       (call float (ref W (+ (* (call ulong ng) (call ulong (field p K))) (call ulong (+ k_base cw0 j)))))
                       0.0)))))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint ks 0) (< ks 64) (+= ks 8)
          (decl simdgroup_float8x8 a_m)
          (decl simdgroup_float8x8 w_m)
          (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 68)
          (call-stmt simdgroup_load w_m (addr (ref2 sW sg_n ks)) 68 (call ulong2 0 0) true)
          (call-stmt simdgroup_multiply_accumulate acc a_m w_m acc))
        (tg-barrier))
      (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
      (call-stmt simdgroup_store acc (+ sOut sg_n) 32)
      (tg-barrier)
      (when valid_a
        (decl uint co (shl (bit-and tid 15) 1))
        (when (< (+ n0 co) (field p N))
          (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 co))))
                (ref sOut (+ (* r_a 32) co))))
        (when (< (+ n0 co 1) (field p N))
          (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 co 1))))
                (ref sOut (+ (* r_a 32) co 1))))))))

(def (stage-msl-gemm-f16-0ulp-8x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "gemm_f16_0ulp_8x64" "kont_msl_gemm_f16_0ulp_8x64" dim
    +f16-gemm-helpers-cst+ +f16-gemm-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 8))
      (decl uint n0 (* (field tgid x) 64))
      (tg-array2 float sA 8 36)
      (tg-array2 float sW 64 36)
      (decl simdgroup_float8x8 c0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl uint sg_n (* sg 16))
      (decl uint r0 (shr tid 3))
      (decl uint c0_idx (shl (bit-and tid 7) 2))
      (decl bool load_a (< r0 8))
      (decl uint bg (+ b0 r0))
      (decl bool valid_a (and load_a (< bg (field p B))))
      (when (and load_a (== valid_a false))
        (set! (deref-cast (threadgroup float4*) (addr (ref2 sA r0 c0_idx))) (call float4 0.0)))
      (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 32)
        (when valid_a
          (call-stmt kont_f16_load_a4 (addr (ref2 sA r0 c0_idx)) A bg (field p B) k_base c0_idx (field p K)))
        (pragma-unroll)
        (for (decl uint rr 0) (< rr 64) (+= rr 16)
          (call-stmt kont_f16_load_w4 (addr (ref2 sW (+ r0 rr) c0_idx)) W (+ n0 r0 rr) (field p N) k_base c0_idx (field p K)))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint ks 0) (< ks 32) (+= ks 8)
          (decl simdgroup_float8x8 a_m)
          (decl simdgroup_float8x8 w0)
          (decl simdgroup_float8x8 w1)
          (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 36)
          (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks)) 36 (call ulong2 0 0) true)
          (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks)) 36 (call ulong2 0 0) true)
          (call-stmt simdgroup_multiply_accumulate c0 a_m w0 c0)
          (call-stmt simdgroup_multiply_accumulate c1 a_m w1 c1))
        (tg-barrier))
      (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
      (call-stmt simdgroup_store c0 (+ sOut sg_n 0) 64)
      (call-stmt simdgroup_store c1 (+ sOut sg_n 8) 64)
      (tg-barrier)
      (when valid_a
        (for (decl uint j 0) (< j 4) (++ j)
          (when (< (+ n0 c0_idx j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c0_idx j))))
                  (ref sOut (+ (* r0 64) c0_idx j))))
          (when (< (+ n0 c0_idx 32 j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c0_idx 32 j))))
                  (ref sOut (+ (* r0 64) c0_idx 32 j)))))))))

(def (stage-msl-gemm-f16-0ulp-16x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "gemm_f16_0ulp_16x64" "kont_msl_gemm_f16_0ulp_16x64" dim
    +f16-gemm-helpers-cst+ +f16-gemm-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 16))
      (decl uint n0 (* (field tgid x) 64))
      (tg-array2 float sA 16 36)
      (tg-array2 float sW 64 36)
      (decl simdgroup_float8x8 c0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c2 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c3 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl uint sg_m (* (shr sg 1) 8))
      (decl uint sg_n (* (bit-and sg 1) 32))
      (decl uint r0 (shr tid 3))
      (decl uint c0_idx (shl (bit-and tid 7) 2))
      (decl uint bg (+ b0 r0))
      (decl bool valid_a (< bg (field p B)))
      (when (== valid_a false)
        (set! (deref-cast (threadgroup float4*) (addr (ref2 sA r0 c0_idx))) (call float4 0.0)))
      (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 32)
        (when valid_a
          (call-stmt kont_f16_load_a4 (addr (ref2 sA r0 c0_idx)) A bg (field p B) k_base c0_idx (field p K)))
        (pragma-unroll)
        (for (decl uint rr 0) (< rr 64) (+= rr 16)
          (call-stmt kont_f16_load_w4 (addr (ref2 sW (+ r0 rr) c0_idx)) W (+ n0 r0 rr) (field p N) k_base c0_idx (field p K)))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint ks 0) (< ks 32) (+= ks 8)
          (decl simdgroup_float8x8 a_m)
          (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
          (decl simdgroup_float8x8 w2) (decl simdgroup_float8x8 w3)
          (call-stmt simdgroup_load a_m (addr (ref2 sA sg_m ks)) 36)
          (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks))  36 (call ulong2 0 0) true)
          (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks))  36 (call ulong2 0 0) true)
          (call-stmt simdgroup_load w2 (addr (ref2 sW (+ sg_n 16) ks)) 36 (call ulong2 0 0) true)
          (call-stmt simdgroup_load w3 (addr (ref2 sW (+ sg_n 24) ks)) 36 (call ulong2 0 0) true)
          (call-stmt simdgroup_multiply_accumulate c0 a_m w0 c0)
          (call-stmt simdgroup_multiply_accumulate c1 a_m w1 c1)
          (call-stmt simdgroup_multiply_accumulate c2 a_m w2 c2)
          (call-stmt simdgroup_multiply_accumulate c3 a_m w3 c3))
        (tg-barrier))
      (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
      (call-stmt simdgroup_store c0 (+ sOut (* sg_m 64) sg_n 0)  64)
      (call-stmt simdgroup_store c1 (+ sOut (* sg_m 64) sg_n 8)  64)
      (call-stmt simdgroup_store c2 (+ sOut (* sg_m 64) sg_n 16) 64)
      (call-stmt simdgroup_store c3 (+ sOut (* sg_m 64) sg_n 24) 64)
      (tg-barrier)
      (when valid_a
        (for (decl uint j 0) (< j 4) (++ j)
          (when (< (+ n0 c0_idx j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c0_idx j))))
                  (ref sOut (+ (* r0 64) c0_idx j))))
          (when (< (+ n0 c0_idx 32 j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c0_idx 32 j))))
                  (ref sOut (+ (* r0 64) c0_idx 32 j)))))))))

(def (stage-msl-gemm-f16-0ulp-32x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "gemm_f16_0ulp_32x64" "kont_msl_gemm_f16_0ulp_32x64" dim
    +f16-gemm-helpers-cst+ +f16-gemm-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 32))
      (decl uint n0 (* (field tgid x) 64))
      (tg-array2 float sA 32 36)
      (tg-array2 float sW 64 36)
      (array-decl simdgroup_float8x8 c 8)
      (unroll-for idx 8 (set! (ref c idx) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
      (decl uint sg_m (* (shr sg 1) 16))
      (decl uint sg_n (* (bit-and sg 1) 32))
      (decl uint r0 (shr tid 3))
      (decl uint c0_idx (shl (bit-and tid 7) 2))
      (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 32)
        (pragma-unroll)
        (for (decl uint rr 0) (< rr 32) (+= rr 16)
          (call-stmt kont_f16_load_a4 (addr (ref2 sA (+ r0 rr) c0_idx)) A (+ b0 r0 rr) (field p B) k_base c0_idx (field p K)))
        (pragma-unroll)
        (for (decl uint rr 0) (< rr 64) (+= rr 16)
          (call-stmt kont_f16_load_w4 (addr (ref2 sW (+ r0 rr) c0_idx)) W (+ n0 r0 rr) (field p N) k_base c0_idx (field p K)))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint ks 0) (< ks 32) (+= ks 8)
          (decl simdgroup_float8x8 a0)
          (decl simdgroup_float8x8 a1)
          (call-stmt simdgroup_load a0 (addr (ref2 sA (+ sg_m 0) ks)) 36)
          (call-stmt simdgroup_load a1 (addr (ref2 sA (+ sg_m 8) ks)) 36)
          ,@(%f16-mma-2x4-stmts))
        (tg-barrier))
      (when (and (<= (+ b0 32) (field p B)) (<= (+ n0 64) (field p N)))
        ,@(%f16-store-2x4-dev-stmts)
        (return))
      (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
      ,@(%f16-store-2x4-tg-stmts (c-ident 'sOut) (c-ident 'sg_n) 64)
      (tg-barrier)
      (pragma-unroll)
      (for (decl uint rr 0) (< rr 32) (+= rr 16)
        (decl uint ra (+ r0 rr))
        (decl uint bg (+ b0 ra))
        (when (< bg (field p B))
          (for (decl uint j 0) (< j 4) (++ j)
            (when (< (+ n0 c0_idx j) (field p N))
              (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c0_idx j))))
                    (ref sOut (+ (* ra 64) c0_idx j))))
            (when (< (+ n0 c0_idx 32 j) (field p N))
              (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c0_idx 32 j))))
                    (ref sOut (+ (* ra 64) c0_idx 32 j))))))))))

(def (stage-msl-gemm-f16-0ulp-64x64-dirA (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "gemm_f16_0ulp_64x64_dirA" "kont_msl_gemm_f16_0ulp_64x64_dirA" dim
    '() +f16-gemm-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 64))
      (decl uint n0 (* (field tgid x) 64))
      (tg-array2 float sW 64 36)
      (array-decl simdgroup_float8x8 c 8)
      (unroll-for idx 8 (set! (ref c idx) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
      (decl uint sg_m (* (shr sg 1) 16))
      (decl uint sg_n (* (bit-and sg 1) 32))
      (decl uint r0 (shr tid 3))
      (decl uint c0_idx (shl (bit-and tid 7) 2))
      (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 32)
        (pragma-unroll)
        (for (decl uint rr 0) (< rr 64) (+= rr 32)
          (decl uint rw (+ r0 rr))
          (set! (deref-cast (threadgroup float4*) (addr (ref2 sW rw c0_idx)))
                (call float4 (deref-cast (device const half4*)
                                         (+ W (* (call ulong (+ n0 rw)) (call ulong (field p K)))
                                            (call ulong (+ k_base c0_idx)))))))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint ks 0) (< ks 32) (+= ks 8)
          (decl simdgroup_float8x8 a0)
          (decl simdgroup_float8x8 a1)
          (call-stmt simdgroup_load a0
                     (+ A (* (call ulong (+ b0 sg_m 0)) (call ulong (field p K))) (call ulong (+ k_base ks)))
                     (call ulong (field p K)))
          (call-stmt simdgroup_load a1
                     (+ A (* (call ulong (+ b0 sg_m 8)) (call ulong (field p K))) (call ulong (+ k_base ks)))
                     (call ulong (field p K)))
          ,@(%f16-mma-2x4-stmts))
        (tg-barrier))
      ,@(%f16-store-2x4-dev-stmts))))

(def (%f16-64x64-edge-store-stmts)
  (gpu-dsl-stmts #f
    (pragma-unroll)
    (for (decl uint rr 0) (< rr 64) (+= rr 32)
      (decl uint ra (+ r0 rr))
      (decl uint bg (+ b0 ra))
      (when (< bg (field p B))
        (if (< (+ n0 c0_idx 3) (field p N))
          ((set! (deref-cast (device float4*) (+ C (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c0_idx))))
                 (deref-cast (threadgroup float4*) (+ outL (* ra 32) c0_idx))))
          ((for (decl uint j 0) (< j 4) (++ j)
             (when (< (+ n0 c0_idx j) (field p N))
               (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c0_idx j))))
                     (ref outL (+ (* ra 32) c0_idx j)))))))
        (if (< (+ n0 32 c0_idx 3) (field p N))
          ((set! (deref-cast (device float4*) (+ C (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 32 c0_idx))))
                 (deref-cast (threadgroup float4*) (+ outR (* ra 32) c0_idx))))
          ((for (decl uint j 0) (< j 4) (++ j)
             (when (< (+ n0 32 c0_idx j) (field p N))
               (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 32 c0_idx j))))
                     (ref outR (+ (* ra 32) c0_idx j)))))))))))

(def (stage-msl-gemm-f16-0ulp-64x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "gemm_f16_0ulp_64x64" "kont_msl_gemm_f16_0ulp_64x64" dim
    +f16-gemm-helpers-cst+ +f16-gemm-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 64))
      (decl uint n0 (* (field tgid x) 64))
      (tg-array2 float sA 64 36)
      (tg-array2 float sW 64 36)
      (array-decl simdgroup_float8x8 c 8)
      (unroll-for idx 8 (set! (ref c idx) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
      (decl uint sg_m (* (shr sg 1) 16))
      (decl uint sg_n (* (bit-and sg 1) 32))
      (decl uint r0 (shr tid 3))
      (decl uint c0_idx (shl (bit-and tid 7) 2))
      (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 32)
        (pragma-unroll)
        (for (decl uint rr 0) (< rr 64) (+= rr 32)
          (decl uint ra (+ r0 rr))
          (call-stmt kont_f16_load_a4 (addr (ref2 sA ra c0_idx)) A (+ b0 ra) (field p B) k_base c0_idx (field p K))
          (call-stmt kont_f16_load_w4 (addr (ref2 sW ra c0_idx)) W (+ n0 ra) (field p N) k_base c0_idx (field p K)))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint ks 0) (< ks 32) (+= ks 8)
          (decl simdgroup_float8x8 a0)
          (decl simdgroup_float8x8 a1)
          (call-stmt simdgroup_load a0 (addr (ref2 sA (+ sg_m 0) ks)) 36)
          (call-stmt simdgroup_load a1 (addr (ref2 sA (+ sg_m 8) ks)) 36)
          ,@(%f16-mma-2x4-stmts))
        (tg-barrier))
      (when (and (<= (+ b0 64) (field p B)) (<= (+ n0 64) (field p N)))
        ,@(%f16-store-2x4-dev-stmts)
        (return))
      (decl (threadgroup float*) outL (addr (ref2 sA 0 0)))
      (decl (threadgroup float*) outR (addr (ref2 sW 0 0)))
      (decl (threadgroup float*) out_dst (?: (== sg_n 0) outL outR))
      ,@(%f16-store-2x4-tg-stmts (c-ident 'out_dst) (gpu-dsl-expr #f 0) 32)
      (tg-barrier)
      ,@(%f16-64x64-edge-store-stmts))))

;;; =========================================================================
;;; 4. Sparse Row-Gather & Vectorized 32-Lane 0-ULP LM-Head Kernels
;;; =========================================================================

(def (stage-msl-lm-head-sparse-f16 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "lm_head_sparse_f16" "kont_msl_lm_head_sparse_f16" dim
    (cons +sparse-lm-head-params-cst+ +f16-lm-head-helpers-cst+)
    '(((device const float*) A (buffer 0))
      ((device const half*) W (buffer 1))
      ((device const uint*) sparse_ids (buffer 2))
      ((device const uint*) sparse_counts (buffer 3))
      ((device int*) out_tokens (buffer 4))
      ((constant SparseLmHeadParams&) p (buffer 5))
      (uint b threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup)
      (uint sg simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (when (>= b (field p B)) (return))
      (decl uint count (ref sparse_counts b))
      (decl (device const float*) a_row (+ A (* (call ulong b) (call ulong (field p K)))))
      (decl (device const uint*) ids (+ sparse_ids (* (call ulong b) (call ulong (field p max_cands)))))
      (decl float best_v (neg FLT_MAX))
      (decl int best_i (int 2147483647))
      (decl bool found false)
      (decl uint k4 (shr (field p K) 2))
      (decl (device const float4*) a4 (cast (device const float4*) a_row))
      (for (decl uint ci sg) (< ci count) (+= ci 8)
        (decl uint tok_id (ref ids ci))
        (decl (device const half4*) w4 (cast (device const half4*) (+ W (* (call ulong tok_id) (call ulong (field p K))))))
        (decl float4 acc4 (call float4 0.0))
        (for (decl uint i lane) (< i k4) (+= i 32)
          (set! acc4 (fma (ref a4 i) (call float4 (ref w4 i)) acc4)))
        (decl float acc (call kont_f16_simd_sum_down (+ (+ (field acc4 x) (field acc4 y)) (+ (field acc4 z) (field acc4 w)))))
        (when (and (== lane 0)
                   (or (== found false) (> acc best_v) (and (== acc best_v) (< (call int tok_id) best_i))))
          (set! best_v acc)
          (set! best_i (call int tok_id))
          (set! found true)))
      (tg-array float s_val 8)
      (tg-array int s_idx 8)
      (call-stmt kont_sparse_lm_head_finish_tg found best_v best_i s_val s_idx out_tokens b tid sg lane))))

(def (stage-msl-lm-head-sparse-q4 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "lm_head_sparse_q4" "kont_msl_lm_head_sparse_q4" dim
    (cons +sparse-lm-head-params-cst+ +f16-lm-head-helpers-cst+)
    '(((device const float*) A (buffer 0))
      ((device const uchar*) W_q4 (buffer 1))
      ((device const uint*) sparse_ids (buffer 2))
      ((device const uint*) sparse_counts (buffer 3))
      ((device int*) out_tokens (buffer 4))
      ((constant SparseLmHeadParams&) p (buffer 5))
      (uint b threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup)
      (uint sg simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (when (>= b (field p B)) (return))
      (decl uint count (ref sparse_counts b))
      (decl ulong nb (call ulong (shr (field p K) 5)))
      (decl (device const float*) a_row (+ A (* (call ulong b) (call ulong (field p K)))))
      (decl (device const uint*) ids (+ sparse_ids (* (call ulong b) (call ulong (field p max_cands)))))
      (decl (device const uint4*) qw (cast (device const uint4*) W_q4))
      (decl (device const half*) sc (cast (device const half*) (+ W_q4 (field p qs_offset_bytes))))
      (decl float best_v (neg FLT_MAX))
      (decl int best_i (int 2147483647))
      (decl bool found false)
      (for (decl uint ci sg) (< ci count) (+= ci 8)
        (decl uint tok_id (ref ids ci))
        (decl float acc 0.0)
        (for (decl ulong blk (call ulong lane)) (< blk nb) (+= blk (ul 32))
          (decl ulong idx (+ (* (call ulong tok_id) nb) blk))
          (decl uint4 w (ref qw idx))
          (decl float d (call float (ref sc idx)))
          (decl (device const float*) ap (+ a_row (shl blk 5)))
          (decl float blk_sum 0.0)
          (array-decl uint words 4)
          (set! (ref words 0) (field w x))
          (set! (ref words 1) (field w y))
          (set! (ref words 2) (field w z))
          (set! (ref words 3) (field w w))
          (unroll-for wi 4
            (decl uint wd (ref words wi))
            (unroll-for ni 8
              (set! blk_sum (+ blk_sum (* (ref ap (+ (* wi 8) ni))
                                          (* (call float (- (call int (bit-and (shr wd (* ni 4)) 15)) (int 8))) d))))))
          (set! acc (+ acc blk_sum)))
        (set! acc (call kont_f16_simd_sum_down acc))
        (when (and (== lane 0)
                   (or (== found false) (> acc best_v) (and (== acc best_v) (< (call int tok_id) best_i))))
          (set! best_v acc)
          (set! best_i (call int tok_id))
          (set! found true)))
      (tg-array float s_val 8)
      (tg-array int s_idx 8)
      (call-stmt kont_sparse_lm_head_finish_tg found best_v best_i s_val s_idx out_tokens b tid sg lane))))

(def (stage-msl-lm-head-f16-vec4-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "lm_head_f16_vec4_0ulp" "kont_msl_lm_head_f16_vec4_0ulp" dim
    +f16-lm-head-helpers-cst+
    '(((device const float*) A (buffer 0))
      ((device const half*) W (buffer 1))
      ((device float*) C (buffer 2))
      ((constant GemmParams&) p (buffer 3))
      (uint2 tgid threadgroup_position_in_grid)
      (uint sg simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (decl uint b (field tgid y))
      (decl uint n (+ (* (field tgid x) 4) sg))
      (when (or (>= b (field p B)) (>= n (field p N))) (return))
      (decl (device const float4*) a4 (cast (device const float4*) (+ A (* (call ulong b) (call ulong (field p K))))))
      (decl (device const half4*)  w4 (cast (device const half4*)  (+ W (* (call ulong n) (call ulong (field p K))))))
      (decl uint k4 (shr (field p K) 2))
      (decl float4 acc4 (call float4 0.0))
      (for (decl uint i lane) (< i k4) (+= i 32)
        (set! acc4 (fma (ref a4 i) (call float4 (ref w4 i)) acc4)))
      (decl float acc (call kont_f16_simd_sum_down (+ (+ (field acc4 x) (field acc4 y)) (+ (field acc4 z) (field acc4 w)))))
      (when (== lane 0)
        (set! (ref C (+ (* (call ulong b) (call ulong (field p N))) (call ulong n))) acc)))))

(def (stage-msl-lm-head-f16-vec4-b4-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (%f16-finalize "lm_head_f16_vec4_b4_0ulp" "kont_msl_lm_head_f16_vec4_b4_0ulp" dim
    +f16-lm-head-helpers-cst+
    '(((device const float*) A (buffer 0))
      ((device const half*) W (buffer 1))
      ((device float*) C (buffer 2))
      ((constant GemmParams&) p (buffer 3))
      (uint2 tgid threadgroup_position_in_grid)
      (uint sg simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 4))
      (decl uint n (+ (* (field tgid x) 4) sg))
      (when (or (>= b0 (field p B)) (>= n (field p N))) (return))
      (decl uint k4 (shr (field p K) 2))
      (decl (device const half4*) w4 (cast (device const half4*) (+ W (* (call ulong n) (call ulong (field p K))))))
      (decl bool v1 (< (+ b0 1) (field p B)))
      (decl bool v2 (< (+ b0 2) (field p B)))
      (decl bool v3 (< (+ b0 3) (field p B)))
      (decl (device const float4*) a0 (cast (device const float4*) (+ A (* (call ulong (+ b0 0)) (call ulong (field p K))))))
      (decl (device const float4*) a1 (?: v1 (cast (device const float4*) (+ A (* (call ulong (+ b0 1)) (call ulong (field p K))))) a0))
      (decl (device const float4*) a2 (?: v2 (cast (device const float4*) (+ A (* (call ulong (+ b0 2)) (call ulong (field p K))))) a0))
      (decl (device const float4*) a3 (?: v3 (cast (device const float4*) (+ A (* (call ulong (+ b0 3)) (call ulong (field p K))))) a0))
      (decl float4 c0 (call float4 0.0)) (decl float4 c1 (call float4 0.0))
      (decl float4 c2 (call float4 0.0)) (decl float4 c3 (call float4 0.0))
      (for (decl uint i lane) (< i k4) (+= i 32)
        (decl float4 wf (call float4 (ref w4 i)))
        (set! c0 (fma (ref a0 i) wf c0))
        (when v1 (set! c1 (fma (ref a1 i) wf c1)))
        (when v2 (set! c2 (fma (ref a2 i) wf c2)))
        (when v3 (set! c3 (fma (ref a3 i) wf c3))))
      (decl float s0 (call kont_f16_simd_sum_down (+ (+ (field c0 x) (field c0 y)) (+ (field c0 z) (field c0 w)))))
      (when (== lane 0) (set! (ref C (+ (* (call ulong (+ b0 0)) (call ulong (field p N))) (call ulong n))) s0))
      (when v1
        (decl float s1 (call kont_f16_simd_sum_down (+ (+ (field c1 x) (field c1 y)) (+ (field c1 z) (field c1 w)))))
        (when (== lane 0) (set! (ref C (+ (* (call ulong (+ b0 1)) (call ulong (field p N))) (call ulong n))) s1)))
      (when v2
        (decl float s2 (call kont_f16_simd_sum_down (+ (+ (field c2 x) (field c2 y)) (+ (field c2 z) (field c2 w)))))
        (when (== lane 0) (set! (ref C (+ (* (call ulong (+ b0 2)) (call ulong (field p N))) (call ulong n))) s2)))
      (when v3
        (decl float s3 (call kont_f16_simd_sum_down (+ (+ (field c3 x) (field c3 y)) (+ (field c3 z) (field c3 w)))))
        (when (== lane 0) (set! (ref C (+ (* (call ulong (+ b0 3)) (call ulong (field p N))) (call ulong n))) s3))))))

(def (emit-f16-gemm-kernels) => :list
  (list
    (cons (stage-msl-gemm-f16-0ulp-8x32)       "kont_msl_gemm_f16_0ulp_8x32")
    (cons (stage-msl-gemm-f16-0ulp-8x64)       "kont_msl_gemm_f16_0ulp_8x64")
    (cons (stage-msl-gemm-f16-0ulp-16x64)      "kont_msl_gemm_f16_0ulp_16x64")
    (cons (stage-msl-gemm-f16-0ulp-32x64)      "kont_msl_gemm_f16_0ulp_32x64")
    (cons (stage-msl-gemm-f16-0ulp-64x64-dirA) "kont_msl_gemm_f16_0ulp_64x64_dirA")
    (cons (stage-msl-gemm-f16-0ulp-64x64)      "kont_msl_gemm_f16_0ulp_64x64")
    (cons (stage-msl-lm-head-sparse-f16)       "kont_msl_lm_head_sparse_f16")
    (cons (stage-msl-lm-head-sparse-q4)        "kont_msl_lm_head_sparse_q4")
    (cons (stage-msl-lm-head-f16-vec4-0ulp)    "kont_msl_lm_head_f16_vec4_0ulp")
    (cons (stage-msl-lm-head-f16-vec4-b4-0ulp) "kont_msl_lm_head_f16_vec4_b4_0ulp")))
