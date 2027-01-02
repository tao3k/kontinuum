;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL 10-Dtype Dequantization Traits Prelude
;;; (`kernel/tile-pipeline/features/unary-quant-ast/dequant-traits-ast.ss`, ADR-0022 / ADR-0071):
;;;   Single-source replacement for `csrc/backends/metal/shaders_dequant_traits.h`
;;;   shared identically by dense `quant-ext-ast` / `fused-ext-ast` (via
;;;   `metal_runtime.m`) and MLA / Sparse MoE (`metal_mla_moe_lifecycle.m`).
;;;   Replaces the 10 C++ `struct Kont*Loader` trait structs with 10 plain
;;;   `static inline void kont_load16_<dtype>(...)` functions while preserving
;;;   all constant LUTs, branchless scalar helpers, and `kont_read_wt_elem_8dt`
;;;   at literal 0-ULP (`memcmp == 0`) fidelity.
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl)

(export build-dequant-traits-unit
        emit-dequant-traits-msl)

;;; =========================================================================
;;; 1. Constant LUTs & Shared Micro-Combinators
;;; =========================================================================

(def (%unused-param (sym : :symbol)) => c-node
  (c-expr-stmt (c-cast (c-type-spec '() 'void) (c-ident sym))))

(def +k-mxfp4-lut-cst+
  (c-var-decl
    (c-type-spec '(constant) 'float)
    (list (c-declarator 'k_kont_mxfp4_e2m1_lut 16
            (c-init-list
              (map (lambda (v) (c-lower-lit 'f v #f))
                   '(0.0 0.5 1.0 1.5 2.0 3.0 4.0 6.0
                     0.0 -0.5 -1.0 -1.5 -2.0 -3.0 -4.0 -6.0)))))))

(def +k-ptq1-pow3-cst+
  (c-var-decl
    (c-type-spec '(constant) 'uchar)
    (list (c-declarator 'k_kont_ptq1_pow3 5
            (c-init-list
              (map (lambda (v) (c-lower-lit 'u v #f)) '(1 3 9 27 81)))))))

(def (%zero-dst16-stmts)
  (gpu-dsl-stmts #f
    (pragma-unroll)
    (for (decl uint j 0) (< j 16) (+= j 4)
      (set! (deref-cast (threadgroup float4*) (+ dst16 j)) (call float4 0.0)))))

(def +load16-params+
  '(((device const uchar*) W_raw)
    (ulong q4_qs_off)
    (uint ng)
    (uint N)
    (uint k_base)
    (uint K)
    (uint h16)
    ((threadgroup float*) dst16)))

(def (%mk-load16 (fn-name : :symbol) (body : :list)) => c-node
  (c-inline-fn #f
    (c-lower-type-spec 'void #f)
    fn-name
    (map (lambda (sp) (c-lower-param (car sp) (cadr sp) #f #f #f)) +load16-params+)
    (c-flatten-stmts body)))

;;; =========================================================================
;;; 2. Scalar Helpers (BF16, F16, FP8_E4M3, E8M0, MXFP4, Q4_K, SIMD32, PTQ1)
;;; =========================================================================

(def (%scalar-helpers-part1)
  (list
    (gpu-dsl-inline #f float kont_bf16_bits_to_f32 ((ushort b))
      (return (call-t as_type (float) (shl (call uint b) 16))))

    (gpu-dsl-inline #f float kont_f16_le_to_f32 ((uchar lo) (uchar hi))
      (decl ushort bits (bit-or (call ushort lo) (shl (call ushort hi) 8)))
      (return (call float (call-t as_type (half) bits))))

    (gpu-dsl-inline #f float kont_fp8_e4m3_unpack ((uchar bits))
      (decl uint u (call uint bits))
      (decl uint sign (shl (bit-and u 128) 24))
      (decl uint em (bit-and u 127))
      (decl uint norm (bit-or sign (shl (+ em (shl 120 3)) 20)))
      (decl uint subn (bit-or sign (call-t as_type (uint) (* (call float em) 0.001953125))))
      (decl uint raw (call select norm subn (< em 8)))
      (return (call select (call-t as_type (float) raw) 0.0 (== em 127))))

    (gpu-dsl-inline #f float kont_e8m0_to_f32 ((uchar e))
      (decl uint u (call uint e))
      (decl uint bits (call select (shl u 23) 4194304 (== u 0)))
      (return (call select (call-t as_type (float) bits) 0.0 (== u 255))))

    +k-mxfp4-lut-cst+

    (gpu-dsl-inline #f float kont_mxfp4_e2m1_to_f32 ((uint nib))
      (return (ref k_kont_mxfp4_e2m1_lut (bit-and nib 15))))

    (gpu-dsl-inline #f float kont_fp8_block_scale
      (((device const uchar*) W_raw) (ulong scale_off) (uint row) (uint col))
      (when (== scale_off (ul 0)) (return 1.0))
      (decl (device const uint*) meta (cast (device const uint*) (+ W_raw scale_off)))
      (decl uint br (ref meta 0))
      (decl uint bc (ref meta 1))
      (decl uint scols (ref meta 2))
      (decl (device const float*) sc (cast (device const float*) (+ W_raw scale_off (ul 16))))
      (return (ref sc (+ (* (call ulong (/ row br)) (call ulong scols)) (call ulong (/ col bc))))))

    (gpu-dsl-inline #f float kont_simd_reduce_sum_0ulp ((float v))
      (set! v (+ v (call simd_shuffle_down v 16)))
      (set! v (+ v (call simd_shuffle_down v 8)))
      (set! v (+ v (call simd_shuffle_down v 4)))
      (set! v (+ v (call simd_shuffle_down v 2)))
      (set! v (+ v (call simd_shuffle_down v 1)))
      (return v))

    (gpu-dsl-inline #f void kont_q4k_scale_min
      (((device const uchar*) sba) (uint sub) ((thread uint&) sc) ((thread uint&) mn))
      (if (< sub 4)
        ((set! sc (call uint (bit-and (ref sba sub) 63)))
         (set! mn (call uint (bit-and (ref sba (+ sub 4)) 63))))
        ((set! sc (bit-or (call uint (bit-and (ref sba (+ sub 4)) 15))
                          (shl (call uint (shr (ref sba (- sub 4)) 6)) 4)))
         (set! mn (bit-or (call uint (shr (ref sba (+ sub 4)) 4))
                          (shl (call uint (shr (ref sba sub) 6)) 4))))))))

(def (%ptq1-scalar-helpers)
  (list
    +k-ptq1-pow3-cst+

    (gpu-dsl-inline #f float kont_ptq1_trit_decode ((uchar byte_q) (uint n) (float d))
      (decl uchar q (call uchar (* byte_q (ref k_kont_ptq1_pow3 n))))
      (decl int t (- (call int (shr (* (call uint q) 3) 8)) (int 1)))
      (return (* (call float t) d)))

    (gpu-dsl-inline #f float kont_ptq1_read_in_block
      (((device const uchar*) bp) (uint sub) (float d))
      (when (< sub 80)
        (return (call kont_ptq1_trit_decode (ref bp (bit-and sub 15)) (shr sub 4) d)))
      (when (< sub 120)
        (decl uint r (- sub 80))
        (return (call kont_ptq1_trit_decode (ref bp (+ 16 (bit-and r 7))) (shr r 3) d)))
      (decl uint r (- sub 120))
      (return (call kont_ptq1_trit_decode (ref bp (+ 24 (bit-and r 1))) (shr r 1) d)))

    (gpu-dsl-inline #f float4 kont_ptq1_decode_u4 ((uchar4 v) (uchar p3) (float d))
      (decl ushort4 q (call ushort4 (* v (call uchar4 p3))))
      (return (* (call float4 (- (call int4 (shr (* q 3) 8)) (int 1))) d)))))

;;; =========================================================================
;;; 3. Unified 10-Dtype `kont_load16_<dtype>` Functions (16 Weights/Call)
;;; =========================================================================

(def (%f16-unpack-u2 u-sym comp-a comp-b (off : :fixnum))
  (let ((u (c-ident u-sym)))
    (gpu-dsl-stmt #f
      (set! (deref-cast (threadgroup float4*) (+ dst16 (u ,off)))
            (call float4
              (call float2 (call-t as_type (half2) (field ,u ,comp-a)))
              (call float2 (call-t as_type (half2) (field ,u ,comp-b))))))))

(def (%q40-unpack-4 w-sym (sh0 : :fixnum) (off : :fixnum))
  (let ((w (c-ident w-sym)))
    (gpu-dsl-stmt #f
      (set! (deref-cast (threadgroup float4*) (+ dst16 (u ,off)))
            (call float4
              (* (call float (- (call int (bit-and (shr ,w (u ,sh0)) 15)) (int 8))) d)
              (* (call float (- (call int (bit-and (shr ,w (u ,(fx+ sh0 4))) 15)) (int 8))) d)
              (* (call float (- (call int (bit-and (shr ,w (u ,(fx+ sh0 8))) 15)) (int 8))) d)
              (* (call float (- (call int (bit-and (shr ,w (u ,(fx+ sh0 12))) 15)) (int 8))) d))))))

(def (%bf16-unpack-u2 u-sym comp-a comp-b (off : :fixnum))
  (let ((u (c-ident u-sym)))
    (gpu-dsl-stmt #f
      (set! (deref-cast (threadgroup float4*) (+ dst16 (u ,off)))
            (call float4
              (call-t as_type (float) (shl (bit-and (field ,u ,comp-a) 65535) 16))
              (call-t as_type (float) (bit-and (field ,u ,comp-a) 4294901760))
              (call-t as_type (float) (shl (bit-and (field ,u ,comp-b) 65535) 16))
              (call-t as_type (float) (bit-and (field ,u ,comp-b) 4294901760)))))))

(def (%fp8-unpack-u4-lane comp (off : :fixnum) sc-expr)
  (let ((mk (lambda (sh)
              (let ((val (if (fx= sh 0)
                           (gpu-dsl-expr #f (call kont_fp8_e4m3_unpack (call uchar (field w ,comp))))
                           (gpu-dsl-expr #f (call kont_fp8_e4m3_unpack (call uchar (shr (field w ,comp) (u ,sh))))))))
                (if sc-expr (gpu-dsl-expr #f (* ,val ,sc-expr)) val)))))
    (gpu-dsl-stmt #f
      (set! (deref-cast (threadgroup float4*) (+ dst16 (u ,off)))
            (call float4 ,(mk 0) ,(mk 8) ,(mk 16) ,(mk 24))))))

(def (%load16-f32-fn)
  (%mk-load16 'kont_load16_f32
    (gpu-dsl-stmts #f
      ,(%unused-param 'q4_qs_off)
      (decl uint c0 (+ k_base (shl h16 4)))
      (if (and (< ng N) (< (+ c0 15) K))
        ((decl (device const float*) wp (+ (cast (device const float*) W_raw) (* (call ulong ng) (call ulong K)) (call ulong c0)))
         (if (== (bit-and K 3) 0)
           ((pragma-unroll)
            (for (decl uint j 0) (< j 16) (+= j 4)
              (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                    (deref-cast (device const float4*) (+ wp j)))))
           ((pragma-unroll)
            (for (decl uint j 0) (< j 16) (+= j 4)
              (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                    (call float4 (ref wp j) (ref wp (+ j 1)) (ref wp (+ j 2)) (ref wp (+ j 3))))))))
        ((decl (device const float*) wr (+ (cast (device const float*) W_raw) (* (call ulong ng) (call ulong K))))
         (for (decl uint j 0) (< j 16) (++ j)
           (set! (ref dst16 j) (?: (and (< ng N) (< (+ c0 j) K)) (ref wr (+ c0 j)) 0.0))))))))

(def (%load16-f16-fn)
  (%mk-load16 'kont_load16_f16
    (gpu-dsl-stmts #f
      ,(%unused-param 'q4_qs_off)
      (decl uint c0 (+ k_base (shl h16 4)))
      (if (and (< ng N) (< (+ c0 15) K))
        ((decl (device const half*) wp (+ (cast (device const half*) W_raw) (* (call ulong ng) (call ulong K)) (call ulong c0)))
         (if (== (bit-and K 7) 0)
           ((decl (device const uint4*) wp4 (cast (device const uint4*) wp))
            (decl uint4 u0 (ref wp4 0))
            (decl uint4 u1 (ref wp4 1))
            ,(%f16-unpack-u2 'u0 'x 'y 0)
            ,(%f16-unpack-u2 'u0 'z 'w 4)
            ,(%f16-unpack-u2 'u1 'x 'y 8)
            ,(%f16-unpack-u2 'u1 'z 'w 12))
           ((if (== (bit-and K 3) 0)
              ((pragma-unroll)
               (for (decl uint j 0) (< j 16) (+= j 4)
                 (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                       (call float4 (deref-cast (device const half4*) (+ wp j))))))
              ((pragma-unroll)
               (for (decl uint j 0) (< j 16) (+= j 4)
                 (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                       (call float4 (call float (ref wp j)) (call float (ref wp (+ j 1)))
                                    (call float (ref wp (+ j 2))) (call float (ref wp (+ j 3)))))))))))
        ((decl (device const half*) wr (+ (cast (device const half*) W_raw) (* (call ulong ng) (call ulong K))))
         (for (decl uint j 0) (< j 16) (++ j)
           (set! (ref dst16 j) (?: (and (< ng N) (< (+ c0 j) K)) (call float (ref wr (+ c0 j))) 0.0))))))))

(def (%load16-q4-0-fn)
  (%mk-load16 'kont_load16_q4_0
    (gpu-dsl-stmts #f
      (if (and (< ng N) (< k_base K))
        ((decl ulong nb (call ulong (shr K 5)))
         (decl ulong blk (call ulong (shr k_base 5)))
         (decl ulong bidx (+ (* (call ulong ng) nb) blk))
         (decl (device const uint*) qs (cast (device const uint*) W_raw))
         (decl (device const half*) sc (cast (device const half*) (+ W_raw q4_qs_off)))
         (decl float d (call float (ref sc bidx)))
         (decl uint w0 (ref qs (+ (* bidx (ul 4)) (call ulong (+ (* h16 2) 0)))))
         (decl uint w1 (ref qs (+ (* bidx (ul 4)) (call ulong (+ (* h16 2) 1)))))
         ,(%q40-unpack-4 'w0 0 0)
         ,(%q40-unpack-4 'w0 16 4)
         ,(%q40-unpack-4 'w1 0 8)
         ,(%q40-unpack-4 'w1 16 12))
        (,@(%zero-dst16-stmts))))))

(def (%load16-bf16-fn)
  (%mk-load16 'kont_load16_bf16
    (gpu-dsl-stmts #f
      ,(%unused-param 'q4_qs_off)
      (decl uint c0 (+ k_base (shl h16 4)))
      (if (and (< ng N) (< (+ c0 15) K))
        ((decl (device const ushort*) wp (+ (cast (device const ushort*) W_raw) (* (call ulong ng) (call ulong K)) (call ulong c0)))
         (if (== (bit-and K 7) 0)
           ((decl (device const uint4*) wp4 (cast (device const uint4*) wp))
            (decl uint4 u0 (ref wp4 0))
            (decl uint4 u1 (ref wp4 1))
            ,(%bf16-unpack-u2 'u0 'x 'y 0)
            ,(%bf16-unpack-u2 'u0 'z 'w 4)
            ,(%bf16-unpack-u2 'u1 'x 'y 8)
            ,(%bf16-unpack-u2 'u1 'z 'w 12))
           ((if (== (bit-and K 3) 0)
              ((pragma-unroll)
               (for (decl uint j 0) (< j 16) (+= j 4)
                 (decl ushort4 b (deref-cast (device const ushort4*) (+ wp j)))
                 (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                       (call float4 (call kont_bf16_bits_to_f32 (field b x)) (call kont_bf16_bits_to_f32 (field b y))
                                    (call kont_bf16_bits_to_f32 (field b z)) (call kont_bf16_bits_to_f32 (field b w))))))
              ((pragma-unroll)
               (for (decl uint j 0) (< j 16) (+= j 4)
                 (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                       (call float4 (call kont_bf16_bits_to_f32 (ref wp (+ j 0))) (call kont_bf16_bits_to_f32 (ref wp (+ j 1)))
                                    (call kont_bf16_bits_to_f32 (ref wp (+ j 2))) (call kont_bf16_bits_to_f32 (ref wp (+ j 3)))))))))))
        ((decl (device const ushort*) wr (+ (cast (device const ushort*) W_raw) (* (call ulong ng) (call ulong K))))
         (for (decl uint j 0) (< j 16) (++ j)
           (set! (ref dst16 j) (?: (and (< ng N) (< (+ c0 j) K)) (call kont_bf16_bits_to_f32 (ref wr (+ c0 j))) 0.0))))))))

(def (%fp8-unscaled-stmts)
  (gpu-dsl-stmts #f
    (if (== (bit-and K 15) 0)
      ((decl uint4 w (deref-cast (device const uint4*) wp))
       ,(%fp8-unpack-u4-lane 'x 0 #f)
       ,(%fp8-unpack-u4-lane 'y 4 #f)
       ,(%fp8-unpack-u4-lane 'z 8 #f)
       ,(%fp8-unpack-u4-lane 'w 12 #f))
      ((if (== (bit-and K 3) 0)
         ((pragma-unroll)
          (for (decl uint j 0) (< j 16) (+= j 4)
            (decl uchar4 b (deref-cast (device const uchar4*) (+ wp j)))
            (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                  (call float4 (call kont_fp8_e4m3_unpack (field b x)) (call kont_fp8_e4m3_unpack (field b y))
                               (call kont_fp8_e4m3_unpack (field b z)) (call kont_fp8_e4m3_unpack (field b w))))))
         ((pragma-unroll)
          (for (decl uint j 0) (< j 16) (+= j 4)
            (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                  (call float4 (call kont_fp8_e4m3_unpack (ref wp (+ j 0))) (call kont_fp8_e4m3_unpack (ref wp (+ j 1)))
                               (call kont_fp8_e4m3_unpack (ref wp (+ j 2))) (call kont_fp8_e4m3_unpack (ref wp (+ j 3))))))))))))

(def (%fp8-scaled-stmts)
  (let ((sc-id (c-ident 'sc)))
    (gpu-dsl-stmts #f
      (decl (device const uint*) meta (cast (device const uint*) (+ W_raw q4_qs_off)))
      (decl uint br (ref meta 0))
      (decl uint bc (ref meta 1))
      (decl uint scols (ref meta 2))
      (decl (device const float*) srow
            (+ (cast (device const float*) (+ W_raw q4_qs_off (ul 16))) (* (call ulong (/ ng br)) (call ulong scols))))
      (decl uint b0 (/ c0 bc))
      (if (== (/ (+ c0 15) bc) b0)
        ((decl float sc (ref srow b0))
         (if (== (bit-and K 15) 0)
           ((decl uint4 w (deref-cast (device const uint4*) wp))
            ,(%fp8-unpack-u4-lane 'x 0 sc-id)
            ,(%fp8-unpack-u4-lane 'y 4 sc-id)
            ,(%fp8-unpack-u4-lane 'z 8 sc-id)
            ,(%fp8-unpack-u4-lane 'w 12 sc-id))
           ((pragma-unroll)
            (for (decl uint j 0) (< j 16) (+= j 4)
              (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                    (call float4 (* (call kont_fp8_e4m3_unpack (ref wp (+ j 0))) sc)
                                 (* (call kont_fp8_e4m3_unpack (ref wp (+ j 1))) sc)
                                 (* (call kont_fp8_e4m3_unpack (ref wp (+ j 2))) sc)
                                 (* (call kont_fp8_e4m3_unpack (ref wp (+ j 3))) sc)))))))
        ((for (decl uint j 0) (< j 16) (++ j)
           (set! (ref dst16 j) (* (call kont_fp8_e4m3_unpack (ref wp j)) (ref srow (/ (+ c0 j) bc))))))))))

(def (%load16-fp8-fn)
  (%mk-load16 'kont_load16_fp8_e4m3
    (gpu-dsl-stmts #f
      (decl uint c0 (+ k_base (shl h16 4)))
      (if (and (< ng N) (< (+ c0 15) K))
        ((decl (device const uchar*) wp (+ W_raw (* (call ulong ng) (call ulong K)) (call ulong c0)))
         (if (== q4_qs_off (ul 0))
           (,@(%fp8-unscaled-stmts))
           (,@(%fp8-scaled-stmts))))
        ((decl (device const uchar*) wr (+ W_raw (* (call ulong ng) (call ulong K))))
         (for (decl uint j 0) (< j 16) (++ j)
           (set! (ref dst16 j)
                 (?: (and (< ng N) (< (+ c0 j) K))
                     (* (call kont_fp8_e4m3_unpack (ref wr (+ c0 j)))
                        (call kont_fp8_block_scale W_raw q4_qs_off ng (+ c0 j)))
                     0.0))))))))

(def (%load16-q8-0-fn)
  (%mk-load16 'kont_load16_q8_0
    (gpu-dsl-stmts #f
      ,(%unused-param 'q4_qs_off)
      (if (and (< ng N) (< k_base K))
        ((decl ulong nb (call ulong (shr K 5)))
         (decl ulong blk (call ulong (shr k_base 5)))
         (decl (device const uchar*) bp (+ W_raw (* (+ (* (call ulong ng) nb) blk) (ul 34))))
         (decl float d (call kont_f16_le_to_f32 (ref bp 0) (ref bp 1)))
         (decl (device const char*) qp (cast (device const char*) (+ bp 2 (shl h16 4))))
         (pragma-unroll)
         (for (decl uint j 0) (< j 16) (+= j 4)
           (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                 (call float4 (* (call float (ref qp (+ j 0))) d) (* (call float (ref qp (+ j 1))) d)
                              (* (call float (ref qp (+ j 2))) d) (* (call float (ref qp (+ j 3))) d)))))
        (,@(%zero-dst16-stmts))))))

(def (%load16-q4-km-fn)
  (%mk-load16 'kont_load16_q4_km
    (gpu-dsl-stmts #f
      ,(%unused-param 'q4_qs_off)
      (if (and (< ng N) (< k_base K))
        ((decl ulong nb (call ulong (shr K 8)))
         (decl ulong sb (call ulong (shr k_base 8)))
         (decl uint sub (bit-and (shr k_base 5) 7))
         (decl uint g (shr sub 1))
         (decl bool hi (!= (bit-and sub 1) 0))
         (decl (device const uchar*) bp (+ W_raw (* (+ (* (call ulong ng) nb) sb) (ul 144))))
         (decl float d (call kont_f16_le_to_f32 (ref bp 0) (ref bp 1)))
         (decl float dmin (call kont_f16_le_to_f32 (ref bp 2) (ref bp 3)))
         (decl uint sc)
         (decl uint mn)
         (call-stmt kont_q4k_scale_min (+ bp 4) sub sc mn)
         (decl float d_eff (* d (call float sc)))
         (decl float m_eff (* dmin (call float mn)))
         (decl (device const uchar*) qp (+ bp 16 (* g 32) (shl h16 4)))
         (pragma-unroll)
         (for (decl uint j 0) (< j 16) (+= j 4)
           (decl uchar b0 (ref qp (+ j 0)))
           (decl uchar b1 (ref qp (+ j 1)))
           (decl uchar b2 (ref qp (+ j 2)))
           (decl uchar b3 (ref qp (+ j 3)))
           (decl float4 qv
                 (?: hi
                     (call float4 (call float (shr b0 4)) (call float (shr b1 4))
                                  (call float (shr b2 4)) (call float (shr b3 4)))
                     (call float4 (call float (bit-and b0 15)) (call float (bit-and b1 15))
                                  (call float (bit-and b2 15)) (call float (bit-and b3 15)))))
           (set! (deref-cast (threadgroup float4*) (+ dst16 j)) (- (* d_eff qv) m_eff))))
        (,@(%zero-dst16-stmts))))))

(def (%q6k-unpack-q q-sym (k : :fixnum))
  (gpu-dsl-stmt #f
    (decl int ,q-sym
          (- (call int
               (bit-or (bit-and (shr (call uint (ref ql (+ j (u ,k)))) ql_sh) 15)
                       (shl (bit-and (shr (call uint (ref qh (+ j (u ,k)))) qh_sh) 3) 4)))
             (int 32)))))

(def (%load16-q6-k-fn)
  (%mk-load16 'kont_load16_q6_k
    (gpu-dsl-stmts #f
      ,(%unused-param 'q4_qs_off)
      (if (and (< ng N) (< k_base K))
        ((decl ulong nb (call ulong (shr K 8)))
         (decl ulong sb (call ulong (shr k_base 8)))
         (decl uint sub (bit-and (shr k_base 5) 7))
         (decl uint half_i (shr sub 2))
         (decl uint quad (bit-and sub 3))
         (decl (device const uchar*) bp (+ W_raw (* (+ (* (call ulong ng) nb) sb) (ul 210))))
         (decl float d (call kont_f16_le_to_f32 (ref bp 208) (ref bp 209)))
         (decl (device const char*) sc (+ (cast (device const char*) (+ bp 192)) (* half_i 8)))
         (decl float ds (* d (call float (ref sc (+ (* quad 2) h16)))))
         (decl uint l0 (shl h16 4))
         (decl (device const uchar*) ql (+ bp (* half_i 64) (?: (!= (bit-and quad 1) 0) 32 0) l0))
         (decl (device const uchar*) qh (+ bp 128 (* half_i 32) l0))
         (decl uint ql_sh (?: (>= quad 2) 4 0))
         (decl uint qh_sh (* quad 2))
         (pragma-unroll)
         (for (decl uint j 0) (< j 16) (+= j 4)
           ,(%q6k-unpack-q 'q0 0)
           ,(%q6k-unpack-q 'q1 1)
           ,(%q6k-unpack-q 'q2 2)
           ,(%q6k-unpack-q 'q3 3)
           (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                 (call float4 (* ds (call float q0)) (* ds (call float q1))
                              (* ds (call float q2)) (* ds (call float q3))))))
        (,@(%zero-dst16-stmts))))))

(def (%load16-mxfp4-fn)
  (%mk-load16 'kont_load16_mxfp4
    (gpu-dsl-stmts #f
      ,(%unused-param 'q4_qs_off)
      (if (and (< ng N) (< k_base K))
        ((decl ulong nb (call ulong (shr K 5)))
         (decl ulong blk (call ulong (shr k_base 5)))
         (decl (device const uchar*) bp (+ W_raw (* (+ (* (call ulong ng) nb) blk) (ul 17))))
         (decl float s (call kont_e8m0_to_f32 (ref bp 0)))
         (decl (device const uchar*) qs (+ bp 1))
         (decl uint sh (?: (== h16 0) 0 4))
         (pragma-unroll)
         (for (decl uint j 0) (< j 16) (+= j 4)
           (decl uchar b0 (ref qs (+ j 0)))
           (decl uchar b1 (ref qs (+ j 1)))
           (decl uchar b2 (ref qs (+ j 2)))
           (decl uchar b3 (ref qs (+ j 3)))
           (set! (deref-cast (threadgroup float4*) (+ dst16 j))
                 (call float4 (* (call kont_mxfp4_e2m1_to_f32 (bit-and (shr (call uint b0) sh) 15)) s)
                              (* (call kont_mxfp4_e2m1_to_f32 (bit-and (shr (call uint b1) sh) 15)) s)
                              (* (call kont_mxfp4_e2m1_to_f32 (bit-and (shr (call uint b2) sh) 15)) s)
                              (* (call kont_mxfp4_e2m1_to_f32 (bit-and (shr (call uint b3) sh) 15)) s)))))
        (,@(%zero-dst16-stmts))))))

(def (%load16-ptq1-fn)
  (%mk-load16 'kont_load16_ptq1
    (gpu-dsl-stmts #f
      ,(%unused-param 'q4_qs_off)
      (if (and (< ng N) (< k_base K))
        ((decl ulong nb (call ulong (shr K 7)))
         (decl ulong blk (call ulong (shr k_base 7)))
         (decl (device const uchar*) bp (+ W_raw (* (+ (* (call ulong ng) nb) blk) (ul 28))))
         (decl float d (call kont_f16_le_to_f32 (ref bp 26) (ref bp 27)))
         (decl uint sub0 (+ (bit-and k_base 127) (shl h16 4)))
         (if (< sub0 80)
           ((decl uchar p3 (ref k_kont_ptq1_pow3 (shr sub0 4)))
            (decl (device const uchar4*) b4 (cast (device const uchar4*) bp))
            (set! (deref-cast (threadgroup float4*) (+ dst16 0)) (call kont_ptq1_decode_u4 (ref b4 0) p3 d))
            (set! (deref-cast (threadgroup float4*) (+ dst16 4)) (call kont_ptq1_decode_u4 (ref b4 1) p3 d))
            (set! (deref-cast (threadgroup float4*) (+ dst16 8)) (call kont_ptq1_decode_u4 (ref b4 2) p3 d))
            (set! (deref-cast (threadgroup float4*) (+ dst16 12)) (call kont_ptq1_decode_u4 (ref b4 3) p3 d)))
           ((if (< sub0 112)
              ((decl uint n0 (shr (- sub0 80) 3))
               (decl uchar p0 (ref k_kont_ptq1_pow3 n0))
               (decl uchar p1 (ref k_kont_ptq1_pow3 (+ n0 1)))
               (decl (device const uchar4*) b4 (cast (device const uchar4*) (+ bp 16)))
               (decl uchar4 v0 (ref b4 0))
               (decl uchar4 v1 (ref b4 1))
               (set! (deref-cast (threadgroup float4*) (+ dst16 0)) (call kont_ptq1_decode_u4 v0 p0 d))
               (set! (deref-cast (threadgroup float4*) (+ dst16 4)) (call kont_ptq1_decode_u4 v1 p0 d))
               (set! (deref-cast (threadgroup float4*) (+ dst16 8)) (call kont_ptq1_decode_u4 v0 p1 d))
               (set! (deref-cast (threadgroup float4*) (+ dst16 12)) (call kont_ptq1_decode_u4 v1 p1 d)))
              ((decl (device const uchar4*) b4 (cast (device const uchar4*) (+ bp 16)))
               (set! (deref-cast (threadgroup float4*) (+ dst16 0)) (call kont_ptq1_decode_u4 (ref b4 0) 81 d))
               (set! (deref-cast (threadgroup float4*) (+ dst16 4)) (call kont_ptq1_decode_u4 (ref b4 1) 81 d))
               (decl uchar qh0 (ref bp 24))
               (decl uchar qh1 (ref bp 25))
               (decl uchar4 qh_a (call uchar4 qh0 qh1 (call uchar (* qh0 3)) (call uchar (* qh1 3))))
               (decl uchar4 qh_b (call uchar4 (call uchar (* qh0 9)) (call uchar (* qh1 9))
                                              (call uchar (* qh0 27)) (call uchar (* qh1 27))))
               (set! (deref-cast (threadgroup float4*) (+ dst16 8))
                     (* (call float4 (- (call int4 (shr (* (call ushort4 qh_a) 3) 8)) (int 1))) d))
               (set! (deref-cast (threadgroup float4*) (+ dst16 12))
                     (* (call float4 (- (call int4 (shr (* (call ushort4 qh_b) 3) 8)) (int 1))) d)))))))
        (,@(%zero-dst16-stmts))))))

;;; =========================================================================
;;; 4. Total 10-Dtype Element Reader (`kont_read_wt_elem_8dt`)
;;; =========================================================================

(def (%read-wt-elem-low-stmts)
  (gpu-dsl-stmts #f
    (when (== w_dtype 0)
      (return (ref (cast (device const float*) W) (+ (* (call ulong row) (call ulong cols)) (call ulong col)))))
    (when (== w_dtype 1)
      (return (call float (ref (cast (device const half*) W) (+ (* (call ulong row) (call ulong cols)) (call ulong col))))))
    (when (== w_dtype 2)
      (decl ulong nb (call ulong (shr cols 5)))
      (decl ulong blk (call ulong (shr col 5)))
      (decl uint sub (bit-and col 31))
      (decl uint wi (shr sub 3))
      (decl uint ni (bit-and sub 7))
      (decl ulong bidx (+ (* (call ulong row) nb) blk))
      (decl (device const uint*) qs (cast (device const uint*) W))
      (decl (device const half*) sc (cast (device const half*) (+ W q4_qs_off)))
      (decl uint packed (ref qs (+ (* bidx (ul 4)) (call ulong wi))))
      (return (* (call float (- (call int (bit-and (shr packed (* ni 4)) 15)) (int 8))) (call float (ref sc bidx)))))
    (when (== w_dtype 3)
      (return (call kont_bf16_bits_to_f32 (ref (cast (device const ushort*) W) (+ (* (call ulong row) (call ulong cols)) (call ulong col))))))
    (when (== w_dtype 4)
      (return (* (call kont_fp8_e4m3_unpack (ref W (+ (* (call ulong row) (call ulong cols)) (call ulong col))))
                 (call kont_fp8_block_scale W q4_qs_off row col))))
    (when (== w_dtype 6)
      (decl ulong nb (call ulong (shr cols 5)))
      (decl ulong blk (call ulong (shr col 5)))
      (decl uint sub (bit-and col 31))
      (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) blk) (ul 34))))
      (return (* (call float (call-t as_type (char) (ref bp (+ 2 sub))))
                 (call kont_f16_le_to_f32 (ref bp 0) (ref bp 1)))))))

(def (%read-wt-elem-high-stmts)
  (gpu-dsl-stmts #f
    (when (== w_dtype 7)
      (decl ulong nb (call ulong (shr cols 8)))
      (decl ulong sb (call ulong (shr col 8)))
      (decl uint inb (bit-and col 255))
      (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) sb) (ul 144))))
      (decl float d (call kont_f16_le_to_f32 (ref bp 0) (ref bp 1)))
      (decl float dmin (call kont_f16_le_to_f32 (ref bp 2) (ref bp 3)))
      (decl uint sc)
      (decl uint mn)
      (call-stmt kont_q4k_scale_min (+ bp 4) (shr inb 5) sc mn)
      (decl uint g (shr inb 6))
      (decl uint l (bit-and inb 31))
      (decl uchar qb (ref bp (+ 16 (* g 32) l)))
      (decl uint qv (?: (== (bit-and inb 32) 0) (call uint (bit-and qb 15)) (call uint (shr qb 4))))
      (return (- (* (* d (call float sc)) (call float qv)) (* dmin (call float mn)))))
    (when (== w_dtype 8)
      (decl ulong nb (call ulong (shr cols 8)))
      (decl ulong sb (call ulong (shr col 8)))
      (decl uint inb (bit-and col 255))
      (decl uint half_i (shr inb 7))
      (decl uint rem (bit-and inb 127))
      (decl uint quad (shr rem 5))
      (decl uint l (bit-and rem 31))
      (decl uint is (shr l 4))
      (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) sb) (ul 210))))
      (decl (device const uchar*) ql (+ bp (* half_i 64)))
      (decl (device const uchar*) qh (+ bp 128 (* half_i 32)))
      (decl (device const char*) sc (+ (cast (device const char*) (+ bp 192)) (* half_i 8)))
      (decl float d (call kont_f16_le_to_f32 (ref bp 208) (ref bp 209)))
      (decl uint ql_v
            (?: (== quad 0) (call uint (bit-and (ref ql l) 15))
                (?: (== quad 1) (call uint (bit-and (ref ql (+ l 32)) 15))
                    (?: (== quad 2) (call uint (shr (ref ql l) 4))
                        (call uint (shr (ref ql (+ l 32)) 4))))))
      (decl uint qh_v (bit-and (shr (call uint (ref qh l)) (* quad 2)) 3))
      (decl int q (- (call int (bit-or ql_v (shl qh_v 4))) (int 32)))
      (return (* (* d (call float (ref sc (+ is (* quad 2))))) (call float q))))
    (when (== w_dtype 10)
      (decl ulong nb (call ulong (shr cols 5)))
      (decl ulong blk (call ulong (shr col 5)))
      (decl uint sub (bit-and col 31))
      (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) blk) (ul 17))))
      (decl uchar qb (ref bp (+ 1 (bit-and sub 15))))
      (decl uint nib (?: (< sub 16) (call uint (bit-and qb 15)) (call uint (shr qb 4))))
      (return (* (call kont_mxfp4_e2m1_to_f32 nib) (call kont_e8m0_to_f32 (ref bp 0)))))
    (when (== w_dtype 11)
      (decl ulong nb (call ulong (shr cols 7)))
      (decl ulong blk (call ulong (shr col 7)))
      (decl uint sub (bit-and col 127))
      (decl (device const uchar*) bp (+ W (* (+ (* (call ulong row) nb) blk) (ul 28))))
      (return (call kont_ptq1_read_in_block bp sub (call kont_f16_le_to_f32 (ref bp 26) (ref bp 27)))))
    (return 0.0)))

(def (%read-wt-elem-8dt-fn)
  (gpu-dsl-inline #f float kont_read_wt_elem_8dt
    (((device const uchar*) W) (ulong q4_qs_off) (uint row) (uint col) (uint cols) (uint w_dtype))
    ,@(%read-wt-elem-low-stmts)
    ,@(%read-wt-elem-high-stmts)))

;;; =========================================================================
;;; 5. Unit Assembly & Public Emitter
;;; =========================================================================

(def (build-dequant-traits-unit) => c-node
  (let ((unit
          (c-translation-unit
            (append
              (%scalar-helpers-part1)
              (list (%load16-f32-fn)
                    (%load16-f16-fn)
                    (%load16-q4-0-fn)
                    (%load16-bf16-fn)
                    (%load16-fp8-fn)
                    (%load16-q8-0-fn)
                    (%load16-q4-km-fn)
                    (%load16-q6-k-fn)
                    (%load16-mxfp4-fn))
              (%ptq1-scalar-helpers)
              (list (%load16-ptq1-fn)
                    (%read-wt-elem-8dt-fn))))))
    (c-tree-validate! unit)
    (let ((viols (c-tree-audit-0ulp-report unit)))
      (unless (null? viols)
        (error "dequant-traits-ast failed Audit0ULP check" viols)))
    unit))

(def (emit-dequant-traits-msl) => :string
  (c-tree->string (build-dequant-traits-unit)))
