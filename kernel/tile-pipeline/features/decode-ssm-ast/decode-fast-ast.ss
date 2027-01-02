;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL FastCommodity Zero-SRAM B=1 Direct-Register
;;; Decode Microkernels (`kernel/tile-pipeline/features/decode-ssm-ast/decode-fast-ast.ss`):
;;;   Replaces `csrc/backends/metal/shaders_decode_fast.h` (385L, 21 kernels:
;;;   3 specialized 128B-coalesced BF16 kernels + 6 quantized formats x 3 ops
;;;   {gemv, fused_swiglu, fused_multi}) — concatenated in `metal_runtime.m`
;;;   (`omit-std-header? = #t`).
;;;   Eliminates ALL C++ `KontFast*` structs, `template <typename FastLoader>`,
;;;   and `#define KONT_DEFINE_FAST_DECODE_KERNELS` boilerplate using pure
;;;   Scheme parametric `gpu-dsl` kernel generators!
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core)

(export stage-msl-fast-gemv-bf16
        stage-msl-fast-fused-swiglu-bf16
        stage-msl-fast-fused-multi-bf16
        stage-msl-fast-gemv
        stage-msl-fast-fused-swiglu
        stage-msl-fast-fused-multi
        emit-decode-fast-kernels)

(def (%df-finalize op fn-name dim helpers params body) => staged-msl-kernel
  (let* ((cst  (gpu-dsl-unit msl #f
                 (include <metal_stdlib>)
                 (using metal)
                 ,@helpers
                 (kernel ,fn-name ,params ,@body)))
         (_    (c-tree-validate! cst))
         (sram (c-tree-static-sram-bytes cst))
         (_    (when (fx> sram 32768)
                 (error "decode-fast CST exceeded SRAM ceiling" fn-name sram)))
         (src  (c-tree->string cst))
         (dig  (number->string (msl-string-fnv64 src) 16)))
    (make-staged-msl-kernel
      op fn-name dim sram dig
      (string-append fn-name "-" dig)
      src (list 'c-unit cst) #t)))

;;; =========================================================================
;;; 1. Specialized 8-Element (128B Cache-Line) BF16 B=1 Decode Microkernels
;;; =========================================================================

(def (%bf16-dot8-expr a0-sym a1-sym u-sym)
  (let ((a0 (c-ident a0-sym))
        (a1 (c-ident a1-sym))
        (u  (c-ident u-sym)))
    (gpu-dsl-expr #f
      (+ (call dot ,a0
               (call float4
                     (call-t as_type (float) (shl (field ,u x) 16))
                     (call-t as_type (float) (bit-and (field ,u x) (u 4294901760)))
                     (call-t as_type (float) (shl (field ,u y) 16))
                     (call-t as_type (float) (bit-and (field ,u y) (u 4294901760)))))
         (call dot ,a1
               (call float4
                     (call-t as_type (float) (shl (field ,u z) 16))
                     (call-t as_type (float) (bit-and (field ,u z) (u 4294901760)))
                     (call-t as_type (float) (shl (field ,u w) 16))
                     (call-t as_type (float) (bit-and (field ,u w) (u 4294901760)))))))))

(def (%bf16-gemv-core-stmts w-sym c-sym p-sym tgx-sym)
  (let ((w   (c-ident w-sym))
        (c   (c-ident c-sym))
        (p   (c-ident p-sym))
        (tgx (c-ident tgx-sym)))
    (gpu-dsl-stmts #f
      (decl uint row (+ (* ,tgx 4) (shr lane 3)))
      (when (>= row (field ,p N)) (return))
      (decl uint sub (bit-and lane 7))
      (decl float acc 0.0)
      (decl (device const float4*) ap (cast (device const float4*) A))
      (decl (device const uint4*)  wp (cast (device const uint4*) (+ ,w (* (* (call ulong row) (call ulong (field ,p K))) (ul 2)))))
      (decl uint n8 (shr (field ,p K) 3))
      (for (decl uint i sub) (< i n8) (+= i 8)
        (decl uint4 u (ref wp i))
        (decl float4 a0 (ref ap (+ (* i 2) 0)))
        (decl float4 a1 (ref ap (+ (* i 2) 1)))
        (+= acc ,(%bf16-dot8-expr 'a0 'a1 'u)))
      (+= acc (call simd_shuffle_xor acc 4))
      (+= acc (call simd_shuffle_xor acc 2))
      (+= acc (call simd_shuffle_xor acc 1))
      (when (== sub 0) (set! (ref ,c (call ulong row)) acc)))))

(def (stage-msl-fast-gemv-bf16 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%df-finalize "fast_gemv_bf16" "kont_msl_fast_gemv_bf16" dim '()
    '(((device const float*) A (buffer 0))
      ((device const uchar*) W (buffer 1))
      ((device float*) C (buffer 2))
      ((constant Q4GemmParams&) p (buffer 3))
      (uint tgid_x threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup))
    (%bf16-gemv-core-stmts 'W 'C 'p 'tgid_x)))

(def (stage-msl-fast-fused-swiglu-bf16 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%df-finalize "fast_fused_swiglu_bf16" "kont_msl_fast_fused_swiglu_bf16" dim '()
    '(((device const float*) A (buffer 0))
      ((device const uchar*) Wg (buffer 1))
      ((device const uchar*) Wu (buffer 2))
      ((device float*) HB (buffer 3))
      ((constant ExtFusedSwigluParams&) p (buffer 4))
      (uint tgid_x threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (decl uint row (+ (* tgid_x 4) (shr lane 3)))
      (when (>= row (field p F)) (return))
      (decl uint sub (bit-and lane 7))
      (decl float g 0.0)
      (decl float u 0.0)
      (decl (device const float4*) ap (cast (device const float4*) A))
      (decl (device const uint4*) wgp (cast (device const uint4*) (+ Wg (* (* (call ulong row) (call ulong (field p H))) (ul 2)))))
      (decl (device const uint4*) wup (cast (device const uint4*) (+ Wu (* (* (call ulong row) (call ulong (field p H))) (ul 2)))))
      (decl uint n8 (shr (field p H) 3))
      (for (decl uint i sub) (< i n8) (+= i 8)
        (decl float4 a0 (ref ap (+ (* i 2) 0)))
        (decl float4 a1 (ref ap (+ (* i 2) 1)))
        (decl uint4 ug (ref wgp i))
        (+= g ,(%bf16-dot8-expr 'a0 'a1 'ug))
        (decl uint4 uu (ref wup i))
        (+= u ,(%bf16-dot8-expr 'a0 'a1 'uu)))
      (+= g (call simd_shuffle_xor g 4))
      (+= g (call simd_shuffle_xor g 2))
      (+= g (call simd_shuffle_xor g 1))
      (+= u (call simd_shuffle_xor u 4))
      (+= u (call simd_shuffle_xor u 2))
      (+= u (call simd_shuffle_xor u 1))
      (when (== sub 0)
        (set! (ref HB (call ulong row)) (* (/ g (+ 1.0 (expf (neg g)))) u))))))

(def (stage-msl-fast-fused-multi-bf16 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%df-finalize "fast_fused_multi_bf16" "kont_msl_fast_fused_multi_bf16" dim '()
    '(((device const float*) A (buffer 0))
      ((device const uchar*) W0 (buffer 1)) ((device const uchar*) W1 (buffer 2))
      ((device const uchar*) W2 (buffer 3)) ((device const uchar*) W3 (buffer 4))
      ((device float*) C0 (buffer 5)) ((device float*) C1 (buffer 6))
      ((device float*) C2 (buffer 7)) ((device float*) C3 (buffer 8))
      ((constant ExtFusedMultiProjParams&) p (buffer 9))
      (uint tgid_x threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (decl (device const uchar*) W_sel)
      (decl (device float*) C_sel)
      (decl Q4GemmParams gp)
      (decl uint local_x)
      (call-stmt kont_select_multi_proj W0 W1 W2 W3 C0 C1 C2 C3 p tgid_x W_sel C_sel gp local_x)
      ,@(%bf16-gemv-core-stmts 'W_sel 'C_sel 'gp 'local_x))))

;;; =========================================================================
;;; 2. Direct-Register `dot_16` Format Helpers (Zero C++ Structs/Templates)
;;; =========================================================================

(def (%fp8-unpack-vec4 fld-sym)
  (gpu-dsl-expr #f
    (call float4
          (call kont_fp8_e4m3_unpack (call uchar (shr (field u ,fld-sym) 0)))
          (call kont_fp8_e4m3_unpack (call uchar (shr (field u ,fld-sym) 8)))
          (call kont_fp8_e4m3_unpack (call uchar (shr (field u ,fld-sym) 16)))
          (call kont_fp8_e4m3_unpack (call uchar (shr (field u ,fld-sym) 24))))))

(def (%fp8-scale-vec4 base-off)
  (gpu-dsl-expr #f
    (call float4
          (ref sc (+ srow (call ulong (/ (+ c0 (u ,(+ base-off 0))) bc))))
          (ref sc (+ srow (call ulong (/ (+ c0 (u ,(+ base-off 1))) bc))))
          (ref sc (+ srow (call ulong (/ (+ c0 (u ,(+ base-off 2))) bc))))
          (ref sc (+ srow (call ulong (/ (+ c0 (u ,(+ base-off 3))) bc)))))))

(def +fast-dot16-fp8-e4m3-cst+
  (gpu-dsl-inline #f float kont_fast_dot16_fp8_e4m3
    (((device const uchar*) W) (ulong scale_off) (uint row) (uint K) (uint c0)
     (float4 x0) (float4 x1) (float4 x2) (float4 x3))
    (decl uint4 u (deref-cast (device const uint4*) (+ W (* (call ulong row) (call ulong K)) (call ulong c0))))
    (decl float4 w0 ,(%fp8-unpack-vec4 'x))
    (decl float4 w1 ,(%fp8-unpack-vec4 'y))
    (decl float4 w2 ,(%fp8-unpack-vec4 'z))
    (decl float4 w3 ,(%fp8-unpack-vec4 'w))
    (when (== scale_off (ul 0))
      (return (+ (call dot x0 w0) (call dot x1 w1) (call dot x2 w2) (call dot x3 w3))))
    (decl (device const uint*) meta (cast (device const uint*) (+ W scale_off)))
    (decl uint br (ref meta 0))
    (decl uint bc (ref meta 1))
    (decl uint scols (ref meta 2))
    (decl (device const float*) sc (cast (device const float*) (+ W scale_off (ul 16))))
    (decl ulong srow (* (call ulong (/ row br)) (call ulong scols)))
    (decl uint sc0 (/ c0 bc))
    (when (== (/ (+ c0 15) bc) sc0)
      (return (* (+ (call dot x0 w0) (call dot x1 w1) (call dot x2 w2) (call dot x3 w3))
                 (ref sc (+ srow (call ulong sc0))))))
    (return (+ (call dot x0 (* w0 ,(%fp8-scale-vec4 0)))
               (call dot x1 (* w1 ,(%fp8-scale-vec4 4)))
               (call dot x2 (* w2 ,(%fp8-scale-vec4 8)))
               (call dot x3 (* w3 ,(%fp8-scale-vec4 12)))))))

(def +fast-dot16-q8-0-cst+
  (gpu-dsl-inline #f float kont_fast_dot16_q8_0
    (((device const uchar*) W) (uint row) (uint K) (uint c0)
     (float4 x0) (float4 x1) (float4 x2) (float4 x3))
    (decl ulong nb (call ulong (shr K 5)))
    (decl ulong blk (call ulong (shr c0 5)))
    (decl uint h16 (bit-and (shr c0 4) 1))
    (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) blk) (ul 34))))
    (decl float d (call kont_f16_le_to_f32 (ref bp 0) (ref bp 1)))
    (decl (device const char*) qs (cast (device const char*) (+ bp 2 (shl h16 4))))
    (decl float s
          (+ (call dot x0 (call float4 (call float (ref qs  0)) (call float (ref qs  1)) (call float (ref qs  2)) (call float (ref qs  3))))
             (call dot x1 (call float4 (call float (ref qs  4)) (call float (ref qs  5)) (call float (ref qs  6)) (call float (ref qs  7))))
             (call dot x2 (call float4 (call float (ref qs  8)) (call float (ref qs  9)) (call float (ref qs 10)) (call float (ref qs 11))))
             (call dot x3 (call float4 (call float (ref qs 12)) (call float (ref qs 13)) (call float (ref qs 14)) (call float (ref qs 15))))))
    (return (* s d))))

(def (%q4k-nib4 base-off)
  (gpu-dsl-expr #f
    (call float4
          (call float (bit-and (shr (call uint (ref qg (u ,(+ base-off 0)))) hi) 15))
          (call float (bit-and (shr (call uint (ref qg (u ,(+ base-off 1)))) hi) 15))
          (call float (bit-and (shr (call uint (ref qg (u ,(+ base-off 2)))) hi) 15))
          (call float (bit-and (shr (call uint (ref qg (u ,(+ base-off 3)))) hi) 15)))))

(def +fast-dot16-q4-k-cst+
  (gpu-dsl-inline #f float kont_fast_dot16_q4_k
    (((device const uchar*) W) (uint row) (uint K) (uint c0)
     (float4 x0) (float4 x1) (float4 x2) (float4 x3))
    (decl ulong nb (call ulong (shr K 8)))
    (decl ulong blk (call ulong (shr c0 8)))
    (decl uint inb (bit-and c0 255))
    (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) blk) (ul 144))))
    (decl float d    (call kont_f16_le_to_f32 (ref bp 0) (ref bp 1)))
    (decl float dmin (call kont_f16_le_to_f32 (ref bp 2) (ref bp 3)))
    (decl uint sc)
    (decl uint mn)
    (call-stmt kont_q4k_scale_min (+ bp 4) (shr inb 5) sc mn)
    (decl float ds (* d (call float sc)))
    (decl float dm (* dmin (call float mn)))
    (decl uint g (shr inb 6))
    (decl uint hi (?: (!= (bit-and inb 32) 0) 4 0))
    (decl (device const uchar*) qg (+ bp 16 (* g 32) (bit-and inb 16)))
    (decl float4 q0 ,(%q4k-nib4 0))
    (decl float4 q1 ,(%q4k-nib4 4))
    (decl float4 q2 ,(%q4k-nib4 8))
    (decl float4 q3 ,(%q4k-nib4 12))
    (return (+ (call dot x0 (- (* q0 ds) dm))
               (call dot x1 (- (* q1 ds) dm))
               (call dot x2 (- (* q2 ds) dm))
               (call dot x3 (- (* q3 ds) dm))))))

(def (%q6k-elem-expr idx)
  (gpu-dsl-expr #f
    (call float
          (- (call int
                   (bit-or (bit-and (shr (call uint (ref ql (u ,idx))) ql_sh) 15)
                           (shl (bit-and (shr (call uint (ref qh (u ,idx))) qh_sh) 3) 4)))
             (int 32)))))

(def (%q6k-dot4-stmt x-sym base-off)
  (let ((xv (c-ident x-sym)))
    (gpu-dsl-stmt #f
      (+= s (call dot ,xv
                  (call float4
                        ,(%q6k-elem-expr (+ base-off 0))
                        ,(%q6k-elem-expr (+ base-off 1))
                        ,(%q6k-elem-expr (+ base-off 2))
                        ,(%q6k-elem-expr (+ base-off 3))))))))

(def +fast-dot16-q6-k-cst+
  (gpu-dsl-inline #f float kont_fast_dot16_q6_k
    (((device const uchar*) W) (uint row) (uint K) (uint c0)
     (float4 x0) (float4 x1) (float4 x2) (float4 x3))
    (decl ulong nb (call ulong (shr K 8)))
    (decl ulong blk (call ulong (shr c0 8)))
    (decl uint inb (bit-and c0 255))
    (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) blk) (ul 210))))
    (decl uint half_i (shr inb 7))
    (decl uint rem (bit-and inb 127))
    (decl uint quad (shr rem 5))
    (decl uint l0 (bit-and rem 16))
    (decl (device const uchar*) ql (+ bp (* half_i 64) (?: (!= (bit-and quad 1) 0) 32 0) l0))
    (decl (device const uchar*) qh (+ bp 128 (* half_i 32) l0))
    (decl (device const char*)  sc (+ (cast (device const char*) (+ bp 192)) (* half_i 8)))
    (decl float ds (* (call kont_f16_le_to_f32 (ref bp 208) (ref bp 209))
                      (call float (ref sc (+ (shr l0 4) (* quad 2))))))
    (decl uint ql_sh (?: (>= quad 2) 4 0))
    (decl uint qh_sh (* quad 2))
    (decl float s 0.0)
    ,(%q6k-dot4-stmt 'x0 0)
    ,(%q6k-dot4-stmt 'x1 4)
    ,(%q6k-dot4-stmt 'x2 8)
    ,(%q6k-dot4-stmt 'x3 12)
    (return (* s ds))))

(def (%mxfp4-vec4 base-off)
  (gpu-dsl-expr #f
    (call float4
          (call kont_mxfp4_e2m1_to_f32 (bit-and (shr (call uint (ref qs (u ,(+ base-off 0)))) sh) 15))
          (call kont_mxfp4_e2m1_to_f32 (bit-and (shr (call uint (ref qs (u ,(+ base-off 1)))) sh) 15))
          (call kont_mxfp4_e2m1_to_f32 (bit-and (shr (call uint (ref qs (u ,(+ base-off 2)))) sh) 15))
          (call kont_mxfp4_e2m1_to_f32 (bit-and (shr (call uint (ref qs (u ,(+ base-off 3)))) sh) 15)))))

(def +fast-dot16-mxfp4-cst+
  (gpu-dsl-inline #f float kont_fast_dot16_mxfp4
    (((device const uchar*) W) (uint row) (uint K) (uint c0)
     (float4 x0) (float4 x1) (float4 x2) (float4 x3))
    (decl ulong nb (call ulong (shr K 5)))
    (decl ulong blk (call ulong (shr c0 5)))
    (decl uint h16 (bit-and (shr c0 4) 1))
    (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) blk) (ul 17))))
    (decl float sc (call kont_e8m0_to_f32 (ref bp 0)))
    (decl (device const uchar*) qs (+ bp 1))
    (decl uint sh (?: (!= h16 0) 4 0))
    (decl float s
          (+ (call dot x0 ,(%mxfp4-vec4 0))
             (call dot x1 ,(%mxfp4-vec4 4))
             (call dot x2 ,(%mxfp4-vec4 8))
             (call dot x3 ,(%mxfp4-vec4 12))))
    (return (* s sc))))

(def (%ptq1-vec4 base-off)
  (gpu-dsl-expr #f
    (call float4
          (call kont_ptq1_read_in_block bp (+ s0 (u ,(+ base-off 0))) d)
          (call kont_ptq1_read_in_block bp (+ s0 (u ,(+ base-off 1))) d)
          (call kont_ptq1_read_in_block bp (+ s0 (u ,(+ base-off 2))) d)
          (call kont_ptq1_read_in_block bp (+ s0 (u ,(+ base-off 3))) d))))

(def +fast-dot16-ptq1-0-cst+
  (gpu-dsl-inline #f float kont_fast_dot16_ptq1_0
    (((device const uchar*) W) (uint row) (uint K) (uint c0)
     (float4 x0) (float4 x1) (float4 x2) (float4 x3))
    (decl ulong nb (call ulong (shr K 7)))
    (decl ulong blk (call ulong (shr c0 7)))
    (decl uint s0 (bit-and c0 127))
    (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) blk) (ul 28))))
    (decl float d (call kont_f16_le_to_f32 (ref bp 26) (ref bp 27)))
    (return (+ (call dot x0 ,(%ptq1-vec4 0))
               (call dot x1 ,(%ptq1-vec4 4))
               (call dot x2 ,(%ptq1-vec4 8))
               (call dot x3 ,(%ptq1-vec4 12))))))

;; Split-SoA Q4_0 zero-SRAM 128-bit `uint4` full-32-block exact-FP32 loader
;; (1SG-coalesced 512B contiguous DRAM burst, ushort4 unpack, algebraic -8*sum(x)).
(def (%q4-0-u16-vec4 v-sym comp)
  (let ((e (gpu-dsl-expr #f (field ,(c-ident v-sym) ,comp))))
    (gpu-dsl-expr #f
      (call float4
            (call float (bit-and ,e 15))
            (call float (bit-and (shr ,e 4) 15))
            (call float (bit-and (shr ,e 8) 15))
            (call float (shr ,e 12))))))

(def +fast-dot32-q4-0-cst+
  (gpu-dsl-inline #f float kont_fast_dot32_q4_0
    ((uint4 q) (float d)
     (float4 x0) (float4 x1) (float4 x2) (float4 x3)
     (float4 x4) (float4 x5) (float4 x6) (float4 x7) (float xsum8))
    (decl ushort4 lo (call ushort4 (bit-and q (u 65535))))
    (decl ushort4 hi (call ushort4 (shr q 16)))
    (decl float s
          (+ (call dot x0 ,(%q4-0-u16-vec4 'lo 'x))
             (call dot x1 ,(%q4-0-u16-vec4 'hi 'x))
             (call dot x2 ,(%q4-0-u16-vec4 'lo 'y))
             (call dot x3 ,(%q4-0-u16-vec4 'hi 'y))
             (call dot x4 ,(%q4-0-u16-vec4 'lo 'z))
             (call dot x5 ,(%q4-0-u16-vec4 'hi 'z))
             (call dot x6 ,(%q4-0-u16-vec4 'lo 'w))
             (call dot x7 ,(%q4-0-u16-vec4 'hi 'w))))
    (return (* (- s xsum8) d))))

(def (%q4-0-1sg2r-gemv-stmts w-sym c-sym p-sym tgx-sym)
  (let ((w   (c-ident w-sym))
        (c   (c-ident c-sym))
        (p   (c-ident p-sym))
        (tgx (c-ident tgx-sym)))
    (gpu-dsl-stmts #f
      (decl uint row0 (* (+ (* ,tgx 4) sg) 2))
      (when (>= row0 (field ,p N)) (return))
      (decl bool has1 (< (+ row0 1) (field ,p N)))
      (decl uint nb (shr (field ,p K) 5))
      (decl (device const uint4*)  qs4 (cast (device const uint4*) ,w))
      (decl (device const half*)   sc  (cast (device const half*) (+ ,w (field ,p qs_offset_bytes))))
      (decl (device const float4*) ap  (cast (device const float4*) A))
      (decl ulong base0 (* (call ulong row0) (call ulong nb)))
      (decl ulong base1 (+ base0 (call ulong nb)))
      (decl float acc0 0.0)
      (decl float acc1 0.0)
      (for (decl uint blk lane) (< blk nb) (+= blk 32)
        (decl uint xb (shl blk 3))
        (decl float4 x0 (ref ap (+ xb 0))) (decl float4 x1 (ref ap (+ xb 1)))
        (decl float4 x2 (ref ap (+ xb 2))) (decl float4 x3 (ref ap (+ xb 3)))
        (decl float4 x4 (ref ap (+ xb 4))) (decl float4 x5 (ref ap (+ xb 5)))
        (decl float4 x6 (ref ap (+ xb 6))) (decl float4 x7 (ref ap (+ xb 7)))
        (decl float4 xs (+ (+ x0 x1) (+ x2 x3) (+ x4 x5) (+ x6 x7)))
        (decl float xsum8 (* 8.0 (+ (+ (field xs x) (field xs y)) (+ (field xs z) (field xs w)))))
        (+= acc0 (call kont_fast_dot32_q4_0 (ref qs4 (+ base0 (call ulong blk)))
                       (call float (ref sc (+ base0 (call ulong blk))))
                       x0 x1 x2 x3 x4 x5 x6 x7 xsum8))
        (when has1
          (+= acc1 (call kont_fast_dot32_q4_0 (ref qs4 (+ base1 (call ulong blk)))
                         (call float (ref sc (+ base1 (call ulong blk))))
                         x0 x1 x2 x3 x4 x5 x6 x7 xsum8))))
      (set! acc0 (call simd_sum acc0))
      (set! acc1 (call simd_sum acc1))
      (when (== lane 0)
        (set! (ref ,c (call ulong row0)) acc0)
        (when has1 (set! (ref ,c (call ulong (+ row0 1))) acc1))))))

;;; =========================================================================
;;; 3. Parametric Scheme Generators for All 7 Quantized Fast-Decode Formats
;;; =========================================================================

(def (%fast-format-spec (fmt : :symbol))
  (case fmt
    ((fp8_e4m3) (values "fp8_e4m3" 'kont_fast_dot16_fp8_e4m3 +fast-dot16-fp8-e4m3-cst+ #t))
    ((q8_0)     (values "q8_0"     'kont_fast_dot16_q8_0     +fast-dot16-q8-0-cst+     #f))
    ((q4_k)     (values "q4_k"     'kont_fast_dot16_q4_k     +fast-dot16-q4-k-cst+     #f))
    ((q6_k)     (values "q6_k"     'kont_fast_dot16_q6_k     +fast-dot16-q6-k-cst+     #f))
    ((mxfp4)    (values "mxfp4"    'kont_fast_dot16_mxfp4    +fast-dot16-mxfp4-cst+    #f))
    ((ptq1_0)   (values "ptq1_0"   'kont_fast_dot16_ptq1_0   +fast-dot16-ptq1-0-cst+   #f))
    ((q4_0)     (values "q4_0"     'kont_fast_dot32_q4_0     +fast-dot32-q4-0-cst+     #t))
    (else (error "Unsupported fast-decode format" fmt))))

(def (%fast-dot16-call dot-fn uses-scale? w-sym sc-expr k-sym x0-expr x1-expr x2-expr x3-expr)
  (let ((w (c-ident w-sym))
        (k (c-ident k-sym)))
    (if uses-scale?
      (c-call dot-fn (list w sc-expr (c-ident 'row) k (c-ident 'c0) x0-expr x1-expr x2-expr x3-expr))
      (c-call dot-fn (list w (c-ident 'row) k (c-ident 'c0) x0-expr x1-expr x2-expr x3-expr)))))

(def (%fast-gemv-body-stmts dot-fn uses-scale? w-sym c-sym p-sym tgx-sym)
  (let ((c   (c-ident c-sym))
        (p   (c-ident p-sym))
        (tgx (c-ident tgx-sym)))
    (gpu-dsl-stmts #f
      (decl uint row (+ (* ,tgx 4) (shr lane 3)))
      (when (>= row (field ,p N)) (return))
      (decl uint sub (bit-and lane 7))
      (decl float acc 0.0)
      (decl uint K (field ,p K))
      (for (decl uint c0 (* sub 16)) (< c0 K) (+= c0 128)
        (decl (device const float4*) ap (cast (device const float4*) (+ A (call ulong c0))))
        (+= acc ,(%fast-dot16-call dot-fn uses-scale? w-sym
                   (gpu-dsl-expr #f (field ,p qs_offset_bytes)) 'K
                   (gpu-dsl-expr #f (ref ap 0)) (gpu-dsl-expr #f (ref ap 1))
                   (gpu-dsl-expr #f (ref ap 2)) (gpu-dsl-expr #f (ref ap 3)))))
      (+= acc (call simd_shuffle_xor acc 4))
      (+= acc (call simd_shuffle_xor acc 2))
      (+= acc (call simd_shuffle_xor acc 1))
      (when (== sub 0) (set! (ref ,c (call ulong row)) acc)))))

(def (stage-msl-fast-gemv (fmt : :symbol) (dim : :fixnum := 4096)) => staged-msl-kernel
  (if (eq? fmt 'q4_0)
    (%df-finalize "fast_gemv_q4_0" "kont_msl_fast_gemv_q4_0" dim
      (list +fast-dot32-q4-0-cst+)
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q4GemmParams&) p (buffer 3))
        (uint tgid_x threadgroup_position_in_grid)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (%q4-0-1sg2r-gemv-stmts 'W 'C 'p 'tgid_x))
    (let-values (((tag dot-fn helper uses-scale?) (%fast-format-spec fmt)))
      (%df-finalize (string-append "fast_gemv_" tag)
                    (string-append "kont_msl_fast_gemv_" tag) dim
        (list helper)
        '(((device const float*) A (buffer 0))
          ((device const uchar*) W (buffer 1))
          ((device float*) C (buffer 2))
          ((constant Q4GemmParams&) p (buffer 3))
          (uint tgid_x threadgroup_position_in_grid)
          (uint lane thread_index_in_simdgroup))
        (%fast-gemv-body-stmts dot-fn uses-scale? 'W 'C 'p 'tgid_x)))))

(def (stage-msl-fast-fused-swiglu (fmt : :symbol) (dim : :fixnum := 4096)) => staged-msl-kernel
  (if (eq? fmt 'q4_0)
    (%df-finalize "fast_fused_swiglu_q4_0" "kont_msl_fast_fused_swiglu_q4_0" dim
      (list +fast-dot32-q4-0-cst+)
      '(((device const float*) A (buffer 0))
        ((device const uchar*) Wg (buffer 1))
        ((device const uchar*) Wu (buffer 2))
        ((device float*) HB (buffer 3))
        ((constant ExtFusedSwigluParams&) p (buffer 4))
        (uint tgid_x threadgroup_position_in_grid)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (decl uint row0 (* (+ (* tgid_x 4) sg) 2))
        (when (>= row0 (field p F)) (return))
        (decl bool has1 (< (+ row0 1) (field p F)))
        (decl uint nb (shr (field p H) 5))
        (decl (device const uint4*)  qsg (cast (device const uint4*) Wg))
        (decl (device const half*)   scg (cast (device const half*) (+ Wg (field p scale_off_gate))))
        (decl (device const uint4*)  qsu (cast (device const uint4*) Wu))
        (decl (device const half*)   scu (cast (device const half*) (+ Wu (field p scale_off_up))))
        (decl (device const float4*) ap  (cast (device const float4*) A))
        (decl ulong b0 (* (call ulong row0) (call ulong nb)))
        (decl ulong b1 (+ b0 (call ulong nb)))
        (decl float g0 0.0) (decl float g1 0.0)
        (decl float u0 0.0) (decl float u1 0.0)
        (for (decl uint blk lane) (< blk nb) (+= blk 32)
          (decl uint xb (shl blk 3))
          (decl float4 x0 (ref ap (+ xb 0))) (decl float4 x1 (ref ap (+ xb 1)))
          (decl float4 x2 (ref ap (+ xb 2))) (decl float4 x3 (ref ap (+ xb 3)))
          (decl float4 x4 (ref ap (+ xb 4))) (decl float4 x5 (ref ap (+ xb 5)))
          (decl float4 x6 (ref ap (+ xb 6))) (decl float4 x7 (ref ap (+ xb 7)))
          (decl float4 xs (+ (+ x0 x1) (+ x2 x3) (+ x4 x5) (+ x6 x7)))
          (decl float xsum8 (* 8.0 (+ (+ (field xs x) (field xs y)) (+ (field xs z) (field xs w)))))
          (decl ulong idx0 (+ b0 (call ulong blk)))
          (+= g0 (call kont_fast_dot32_q4_0 (ref qsg idx0) (call float (ref scg idx0)) x0 x1 x2 x3 x4 x5 x6 x7 xsum8))
          (+= u0 (call kont_fast_dot32_q4_0 (ref qsu idx0) (call float (ref scu idx0)) x0 x1 x2 x3 x4 x5 x6 x7 xsum8))
          (when has1
            (decl ulong idx1 (+ b1 (call ulong blk)))
            (+= g1 (call kont_fast_dot32_q4_0 (ref qsg idx1) (call float (ref scg idx1)) x0 x1 x2 x3 x4 x5 x6 x7 xsum8))
            (+= u1 (call kont_fast_dot32_q4_0 (ref qsu idx1) (call float (ref scu idx1)) x0 x1 x2 x3 x4 x5 x6 x7 xsum8))))
        (set! g0 (call simd_sum g0)) (set! u0 (call simd_sum u0))
        (set! g1 (call simd_sum g1)) (set! u1 (call simd_sum u1))
        (when (== lane 0)
          (set! (ref HB (call ulong row0)) (* (/ g0 (+ 1.0 (expf (neg g0)))) u0))
          (when has1
            (set! (ref HB (call ulong (+ row0 1))) (* (/ g1 (+ 1.0 (expf (neg g1)))) u1))))))
    (let-values (((tag dot-fn helper uses-scale?) (%fast-format-spec fmt)))
      (%df-finalize (string-append "fast_fused_swiglu_" tag)
                    (string-append "kont_msl_fast_fused_swiglu_" tag) dim
        (list helper)
        '(((device const float*) A (buffer 0))
          ((device const uchar*) Wg (buffer 1))
          ((device const uchar*) Wu (buffer 2))
          ((device float*) HB (buffer 3))
          ((constant ExtFusedSwigluParams&) p (buffer 4))
          (uint tgid_x threadgroup_position_in_grid)
          (uint lane thread_index_in_simdgroup))
        (gpu-dsl-stmts #f
          (decl uint row (+ (* tgid_x 4) (shr lane 3)))
          (when (>= row (field p F)) (return))
          (decl uint sub (bit-and lane 7))
          (decl float g 0.0)
          (decl float u 0.0)
          (decl uint H (field p H))
          (for (decl uint c0 (* sub 16)) (< c0 H) (+= c0 128)
            (decl (device const float4*) ap (cast (device const float4*) (+ A (call ulong c0))))
            (decl float4 x0 (ref ap 0)) (decl float4 x1 (ref ap 1))
            (decl float4 x2 (ref ap 2)) (decl float4 x3 (ref ap 3))
            (+= g ,(%fast-dot16-call dot-fn uses-scale? 'Wg
                     (gpu-dsl-expr #f (field p scale_off_gate)) 'H
                     (c-ident 'x0) (c-ident 'x1) (c-ident 'x2) (c-ident 'x3)))
            (+= u ,(%fast-dot16-call dot-fn uses-scale? 'Wu
                     (gpu-dsl-expr #f (field p scale_off_up)) 'H
                     (c-ident 'x0) (c-ident 'x1) (c-ident 'x2) (c-ident 'x3))))
          (+= g (call simd_shuffle_xor g 4))
          (+= g (call simd_shuffle_xor g 2))
          (+= g (call simd_shuffle_xor g 1))
          (+= u (call simd_shuffle_xor u 4))
          (+= u (call simd_shuffle_xor u 2))
          (+= u (call simd_shuffle_xor u 1))
          (when (== sub 0)
            (set! (ref HB (call ulong row)) (* (/ g (+ 1.0 (expf (neg g)))) u))))))))

(def (stage-msl-fast-fused-multi (fmt : :symbol) (dim : :fixnum := 4096)) => staged-msl-kernel
  (if (eq? fmt 'q4_0)
    (%df-finalize "fast_fused_multi_q4_0" "kont_msl_fast_fused_multi_q4_0" dim
      (list +fast-dot32-q4-0-cst+)
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W0 (buffer 1)) ((device const uchar*) W1 (buffer 2))
        ((device const uchar*) W2 (buffer 3)) ((device const uchar*) W3 (buffer 4))
        ((device float*) C0 (buffer 5)) ((device float*) C1 (buffer 6))
        ((device float*) C2 (buffer 7)) ((device float*) C3 (buffer 8))
        ((constant ExtFusedMultiProjParams&) p (buffer 9))
        (uint tgid_x threadgroup_position_in_grid)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (decl (device const uchar*) W_sel)
        (decl (device float*) C_sel)
        (decl Q4GemmParams gp)
        (decl uint local_x)
        (call-stmt kont_select_multi_proj W0 W1 W2 W3 C0 C1 C2 C3 p tgid_x W_sel C_sel gp local_x)
        ,@(%q4-0-1sg2r-gemv-stmts 'W_sel 'C_sel 'gp 'local_x)))
    (let-values (((tag dot-fn helper uses-scale?) (%fast-format-spec fmt)))
      (%df-finalize (string-append "fast_fused_multi_" tag)
                    (string-append "kont_msl_fast_fused_multi_" tag) dim
        (list helper)
        '(((device const float*) A (buffer 0))
          ((device const uchar*) W0 (buffer 1)) ((device const uchar*) W1 (buffer 2))
          ((device const uchar*) W2 (buffer 3)) ((device const uchar*) W3 (buffer 4))
          ((device float*) C0 (buffer 5)) ((device float*) C1 (buffer 6))
          ((device float*) C2 (buffer 7)) ((device float*) C3 (buffer 8))
          ((constant ExtFusedMultiProjParams&) p (buffer 9))
          (uint tgid_x threadgroup_position_in_grid)
          (uint lane thread_index_in_simdgroup))
        (gpu-dsl-stmts #f
          (decl (device const uchar*) W_sel)
          (decl (device float*) C_sel)
          (decl Q4GemmParams gp)
          (decl uint local_x)
          (call-stmt kont_select_multi_proj W0 W1 W2 W3 C0 C1 C2 C3 p tgid_x W_sel C_sel gp local_x)
          ,@(%fast-gemv-body-stmts dot-fn uses-scale? 'W_sel 'C_sel 'gp 'local_x))))))

(def +decode-fast-quant-formats+ '(fp8_e4m3 q8_0 q4_k q6_k mxfp4 ptq1_0 q4_0))

(def (emit-decode-fast-kernels) => :list
  (append
    (list
      (cons (stage-msl-fast-gemv-bf16)         "kont_msl_fast_gemv_bf16")
      (cons (stage-msl-fast-fused-swiglu-bf16) "kont_msl_fast_fused_swiglu_bf16")
      (cons (stage-msl-fast-fused-multi-bf16)  "kont_msl_fast_fused_multi_bf16"))
    (apply append
      (map (lambda (fmt)
             (let ((s (symbol->string fmt)))
               (list
                 (cons (stage-msl-fast-gemv fmt)         (string-append "kont_msl_fast_gemv_" s))
                 (cons (stage-msl-fast-fused-swiglu fmt) (string-append "kont_msl_fast_fused_swiglu_" s))
                 (cons (stage-msl-fast-fused-multi fmt)  (string-append "kont_msl_fast_fused_multi_" s)))))
           +decode-fast-quant-formats+))))
