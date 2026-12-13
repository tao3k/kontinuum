;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Core Embeddings, 0-ULP RMSNorm, FP32/FP16
;;; Strict GEMM/SwiGLU, and Q4_0 AMX 0-ULP Metal Kernels
;;; (`kernel/tile-pipeline/features/decode-ssm-ast/gemm-core-ast.ss`):
;;;   Replaces `csrc/backends/metal/shaders_gemm.h` (720L, 15 kernels) — FIRST
;;;   part of `metal_runtime.m`'s concatenated `fullSrc`, so it retains
;;;   `#include <metal_stdlib>`, `#include <metal_simdgroup_matrix>`, and
;;;   `using namespace metal;`, defines `EmbedParams`, `Q4EmbedParams`,
;;;   `RmsParams`, `GemmParams`, `Q4GemmParams`, and exports shared `q4_clamp_h4`
;;;   & `q4_unpack_h4` helpers reused by downstream Q4_0 shader parts.
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core)

(export +embed-params-cst+
        +q4-embed-params-cst+
        +rms-params-cst+
        +gemm-params-cst+
        +q4-gemm-params-cst+
        +q4-core-helpers-cst+
        stage-msl-embed-gather
        stage-msl-embed-gather-f16
        stage-msl-embed-gather-q4
        stage-msl-f32-to-f16
        stage-msl-rmsnorm-0ulp
        stage-msl-gemm-0ulp
        stage-msl-gemv-f16-0ulp
        stage-msl-gemm-f16-strict-tile
        stage-msl-pack-gate-up
        stage-msl-gate-up-strict
        stage-msl-gemm-q4-0ulp-8x32
        stage-msl-gemm-q4-0ulp-8x64
        stage-msl-gemm-q4-0ulp-16x64
        stage-msl-gemm-q4-0ulp-32x64
        stage-msl-gemm-q4-0ulp-64x64
        emit-gemm-core-kernels)

(def (%gc-finalize op fn-name dim helpers params body) => staged-msl-kernel
  (let* ((cst  (gpu-dsl-unit msl #f
                 (include <metal_stdlib>)
                 (include <metal_simdgroup_matrix>)
                 (using metal)
                 ,@helpers
                 (kernel ,fn-name ,params ,@body)))
         (_    (c-tree-validate! cst))
         (sram (c-tree-static-sram-bytes cst))
         (_    (when (fx> sram 32768)
                 (error "gemm-core CST exceeded SRAM ceiling" fn-name sram)))
         (src  (c-tree->string cst))
         (dig  (number->string (msl-string-fnv64 src) 16)))
    (make-staged-msl-kernel
      op fn-name dim sram dig
      (string-append fn-name "-" dig)
      src (list 'c-unit cst) #t)))

;;; =========================================================================
;;; 1. Parameter Structs & Shared Q4_0 Inline Helpers
;;; =========================================================================

(def +embed-params-cst+
  (car (gpu-dsl-stmts #f (struct EmbedParams (uint B) (uint H)))))

(def +q4-embed-params-cst+
  (car (gpu-dsl-stmts #f
         (struct Q4EmbedParams (ulong qs_offset_bytes) (uint B) (uint H)))))

(def +rms-params-cst+
  (car (gpu-dsl-stmts #f (struct RmsParams (uint B) (uint H) (float eps)))))

(def +gemm-params-cst+
  (car (gpu-dsl-stmts #f (struct GemmParams (uint B) (uint N) (uint K)))))

(def +q4-gemm-params-cst+
  (car (gpu-dsl-stmts #f
         (struct Q4GemmParams
           (ulong qs_offset_bytes) (uint B) (uint N) (uint K) (uint _pad)))))

(def +q4-core-helpers-cst+
  (list
    (gpu-dsl-inline #f half4 q4_clamp_h4 ((float4 v))
      (return (call half4 (call clamp v -65504.0 65504.0))))

    (gpu-dsl-inline #f void q4_unpack_h4 ((uint w) (half d) ((threadgroup half4*) dst))
      (decl half m8d (* (call half (half -8.0)) d))
      (set! (ref dst 0)
            (fma (call half4
                       (call half (bit-and w 15))
                       (call half (bit-and (shr w 4) 15))
                       (call half (bit-and (shr w 8) 15))
                       (call half (bit-and (shr w 12) 15)))
                 d m8d))
      (set! (ref dst 1)
            (fma (call half4
                       (call half (bit-and (shr w 16) 15))
                       (call half (bit-and (shr w 20) 15))
                       (call half (bit-and (shr w 24) 15))
                       (call half (bit-and (shr w 28) 15)))
                 d m8d)))

    (gpu-dsl-inline #f void q4_load_w_u4
      (((device const uint4*) qw) ((device const half*) sc)
       (uint ng) (ulong nb) (ulong blk) (bool valid_w) ((threadgroup half4*) dst))
      (if (and valid_w (< blk nb))
        ((decl ulong idx (+ (* (call ulong ng) nb) blk))
         (decl uint4 w (ref qw idx))
         (decl half d (ref sc idx))
         (call-stmt q4_unpack_h4 (field w x) d (+ dst 0))
         (call-stmt q4_unpack_h4 (field w y) d (+ dst 2))
         (call-stmt q4_unpack_h4 (field w z) d (+ dst 4))
         (call-stmt q4_unpack_h4 (field w w) d (+ dst 6)))
        ((unroll-for j 8 (set! (ref dst j) (call half4 (half 0.0)))))))

    (gpu-dsl-inline #f void q4_load_w_u2
      (((device const uint2*) q2) ((device const half*) sc)
       (uint ng) (ulong nb) (ulong blk) (uint hi) (bool valid_w) ((threadgroup half4*) dst))
      (if (and valid_w (< blk nb))
        ((decl ulong idx (+ (* (call ulong ng) nb) blk))
         (decl uint2 w (ref q2 (+ (* idx (ul 2)) (call ulong hi))))
         (decl half d (ref sc idx))
         (call-stmt q4_unpack_h4 (field w x) d (+ dst 0))
         (call-stmt q4_unpack_h4 (field w y) d (+ dst 2)))
        ((unroll-for j 4 (set! (ref dst j) (call half4 (half 0.0)))))))))

;;; =========================================================================
;;; 2. Embeddings, F32->F16 Cast, 0-ULP RMSNorm, FP32 GEMM, FP16 GEMV
;;; =========================================================================

(def (%stage-embed-gather (f16? : :boolean) (dim : :fixnum := 4096)) => staged-msl-kernel
  (let ((op  (if f16? "embed_gather_f16" "embed_gather"))
        (fn  (if f16? "kont_msl_embed_gather_f16" "kont_msl_embed_gather"))
        (ty  (if f16? '(device const half*) '(device const float*)))
        (val (if f16?
               (gpu-dsl-expr #f (call float (ref tok_embed (+ (* (call uint tid) (field p H)) h))))
               (gpu-dsl-expr #f (ref tok_embed (+ (* (call uint tid) (field p H)) h))))))
    (%gc-finalize op fn dim (list +embed-params-cst+)
      `((,ty tok_embed (buffer 0))
        ((device const int*) in_tokens (buffer 1))
        ((device float*) X (buffer 2))
        ((constant EmbedParams&) p (buffer 3))
        (uint2 gid thread_position_in_grid))
      (gpu-dsl-stmts #f
        (decl uint h (field gid x))
        (decl uint b (field gid y))
        (when (or (>= b (field p B)) (>= h (field p H))) (return))
        (decl int tid (ref in_tokens b))
        (set! (ref X (+ (* b (field p H)) h)) ,val)))))

(def (stage-msl-embed-gather (dim : :fixnum := 4096)) => staged-msl-kernel
  (%stage-embed-gather #f dim))

(def (stage-msl-embed-gather-f16 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%stage-embed-gather #t dim))

(def (stage-msl-embed-gather-q4 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "embed_gather_q4" "kont_msl_embed_gather_q4" dim
    (list +q4-embed-params-cst+)
    '(((device const uchar*) tok_embed_q4 (buffer 0))
      ((device const int*) in_tokens (buffer 1))
      ((device float*) X (buffer 2))
      ((constant Q4EmbedParams&) p (buffer 3))
      (uint2 gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint b (field gid y))
      (when (or (>= b (field p B)) (>= h (field p H))) (return))
      (decl ulong tid (call ulong (call uint (ref in_tokens b))))
      (decl ulong nb  (call ulong (shr (field p H) 5)))
      (decl ulong blk (call ulong (shr h 5)))
      (decl uint inb (bit-and h 31))
      (decl uint w_i (shr inb 3))
      (decl uint n_i (bit-and inb 7))
      (decl (device const uint*) qs (cast (device const uint*) tok_embed_q4))
      (decl (device const half*) scales (cast (device const half*) (+ tok_embed_q4 (field p qs_offset_bytes))))
      (decl uint word (ref qs (+ (* (+ (* tid nb) blk) (ul 4)) (call ulong w_i))))
      (decl int q (- (call int (bit-and (shr word (* n_i 4)) 15)) (int 8)))
      (decl float d (call float (ref scales (+ (* tid nb) blk))))
      (set! (ref X (+ (* b (field p H)) h)) (* (call float q) d)))))

(def (stage-msl-f32-to-f16 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "f32_to_f16" "kont_msl_f32_to_f16" dim '()
    '(((device const float*) src (buffer 0))
      ((device half*) dst (buffer 1))
      ((constant uint&) len (buffer 2))
      (uint gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (when (< gid len)
        (decl float v (ref src gid))
        (when (> v 65504.0) (set! v 65504.0))
        (when (< v -65504.0) (set! v -65504.0))
        (set! (ref dst gid) (call half v))))))

(def (stage-msl-rmsnorm-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "rmsnorm_0ulp" "kont_msl_rmsnorm_0ulp" dim (list +rms-params-cst+)
    '(((device const float*) X (buffer 0))
      ((device const float*) weight (buffer 1))
      ((device float*) Y (buffer 2))
      ((constant RmsParams&) p (buffer 3))
      (uint b threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup))
    (gpu-dsl-stmts #f
      (when (>= b (field p B)) (return))
      (tg-array float sdata 256)
      (decl uint base (* b (field p H)))
      (decl float partial 0.0)
      (for (decl uint i tid) (< i (field p H)) (+= i 256)
        (decl float v (ref X (+ base i)))
        (set! partial (+ partial (* v v))))
      (set! (ref sdata tid) partial)
      (tg-barrier)
      (for (decl uint stride 128) (> stride 0) (set! stride (shr stride 1))
        (when (< tid stride)
          (set! (ref sdata tid) (+ (ref sdata tid) (ref sdata (+ tid stride)))))
        (tg-barrier))
      (decl float inv_rms (/ 1.0 (sqrtf (+ (/ (ref sdata 0) (call float (field p H))) (field p eps)))))
      (for (decl uint i tid) (< i (field p H)) (+= i 256)
        (set! (ref Y (+ base i)) (* (* (ref X (+ base i)) inv_rms) (ref weight i)))))))

(def (%gemm-0ulp-chunk16-stmts)
  (gpu-dsl-stmts #f
    (decl float t0  (* (ref a_row (+ k  0)) (ref w_row (+ k  0))))
    (decl float t1  (* (ref a_row (+ k  1)) (ref w_row (+ k  1))))
    (decl float t2  (* (ref a_row (+ k  2)) (ref w_row (+ k  2))))
    (decl float t3  (* (ref a_row (+ k  3)) (ref w_row (+ k  3))))
    (decl float t4  (* (ref a_row (+ k  4)) (ref w_row (+ k  4))))
    (decl float t5  (* (ref a_row (+ k  5)) (ref w_row (+ k  5))))
    (decl float t6  (* (ref a_row (+ k  6)) (ref w_row (+ k  6))))
    (decl float t7  (* (ref a_row (+ k  7)) (ref w_row (+ k  7))))
    (decl float t8  (* (ref a_row (+ k  8)) (ref w_row (+ k  8))))
    (decl float t9  (* (ref a_row (+ k  9)) (ref w_row (+ k  9))))
    (decl float t10 (* (ref a_row (+ k 10)) (ref w_row (+ k 10))))
    (decl float t11 (* (ref a_row (+ k 11)) (ref w_row (+ k 11))))
    (decl float t12 (* (ref a_row (+ k 12)) (ref w_row (+ k 12))))
    (decl float t13 (* (ref a_row (+ k 13)) (ref w_row (+ k 13))))
    (decl float t14 (* (ref a_row (+ k 14)) (ref w_row (+ k 14))))
    (decl float t15 (* (ref a_row (+ k 15)) (ref w_row (+ k 15))))
    (decl float s0 (+ (+ t0 t1) (+ t2 t3)))
    (decl float s1 (+ (+ t4 t5) (+ t6 t7)))
    (decl float s2 (+ (+ t8 t9) (+ t10 t11)))
    (decl float s3 (+ (+ t12 t13) (+ t14 t15)))
    (decl float chunk (+ (+ s0 s1) (+ s2 s3)))
    (set! total (+ total chunk))))

(def (stage-msl-gemm-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "gemm_0ulp" "kont_msl_gemm_0ulp" dim (list +gemm-params-cst+)
    '(((device const float*) A (buffer 0))
      ((device const float*) W (buffer 1))
      ((device float*) C (buffer 2))
      ((constant GemmParams&) p (buffer 3))
      (uint2 gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (decl uint n (field gid x))
      (decl uint b (field gid y))
      (when (or (>= b (field p B)) (>= n (field p N))) (return))
      (decl (device const float*) a_row (+ A (* b (field p K))))
      (decl (device const float*) w_row (+ W (* n (field p K))))
      (decl float total 0.0)
      (decl uint k 0)
      (for (set! k 0) (<= (+ k 16) (field p K)) (+= k 16)
        ,@(%gemm-0ulp-chunk16-stmts))
      (for (decl uint kt k) (< kt (field p K)) (++ kt)
        (set! total (+ total (* (ref a_row kt) (ref w_row kt)))))
      (set! (ref C (+ (* b (field p N)) n)) total))))

(def (%gemv-f16-k-loops-stmts)
  (gpu-dsl-stmts #f
    (if (== (bit-and (field p K) 7) 0)
      ((decl uint k8_count (shr (field p K) 3))
       (decl (device const float4*) a4 (cast (device const float4*) a_row))
       (decl (device const half4*)  w4 (cast (device const half4*) w_row))
       (decl float acc0 0.0)
       (decl float acc1 0.0)
       (for (decl uint g lane) (< g k8_count) (+= g 32)
         (decl uint i0 (shl g 1))
         (decl float4 p0 (* (ref a4 i0) (call float4 (ref w4 i0))))
         (decl float4 p1 (* (ref a4 (+ i0 1)) (call float4 (ref w4 (+ i0 1)))))
         (set! acc0 (+ acc0 (+ (+ (field p0 x) (field p0 y)) (+ (field p0 z) (field p0 w)))))
         (set! acc1 (+ acc1 (+ (+ (field p1 x) (field p1 y)) (+ (field p1 z) (field p1 w))))))
       (set! acc (+ acc0 acc1)))
      ((if (== (bit-and (field p K) 3) 0)
         ((decl uint k4_count (shr (field p K) 2))
          (decl (device const float4*) a4 (cast (device const float4*) a_row))
          (decl (device const half4*)  w4 (cast (device const half4*) w_row))
          (for (decl uint idx lane) (< idx k4_count) (+= idx 32)
            (decl float4 pr (* (ref a4 idx) (call float4 (ref w4 idx))))
            (set! acc (+ acc (+ (+ (field pr x) (field pr y)) (+ (field pr z) (field pr w)))))))
         ((for (decl uint k lane) (< k (field p K)) (+= k 32)
            (set! acc (+ acc (* (ref a_row k) (call float (ref w_row k))))))))))))

(def (stage-msl-gemv-f16-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "gemv_f16_0ulp" "kont_msl_gemv_f16_0ulp" dim (list +gemm-params-cst+)
    '(((device const float*) A (buffer 0))
      ((device const half*) W (buffer 1))
      ((device float*) C (buffer 2))
      ((constant GemmParams&) p (buffer 3))
      (uint2 tgid threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup)
      (uint r_tg simdgroup_index_in_threadgroup))
    (gpu-dsl-stmts #f
      (decl uint n (+ (* (field tgid x) 4) r_tg))
      (decl uint b (field tgid y))
      (decl float acc 0.0)
      (when (and (< b (field p B)) (< n (field p N)))
        (decl (device const float*) a_row (+ A (* b (field p K))))
        (decl (device const half*)  w_row (+ W (* n (field p K))))
        ,@(%gemv-f16-k-loops-stmts))
      (set! acc (+ acc (call simd_shuffle_down acc 16)))
      (set! acc (+ acc (call simd_shuffle_down acc 8)))
      (set! acc (+ acc (call simd_shuffle_down acc 4)))
      (set! acc (+ acc (call simd_shuffle_down acc 2)))
      (set! acc (+ acc (call simd_shuffle_down acc 1)))
      (when (and (== lane 0) (< b (field p B)) (< n (field p N)))
        (set! (ref C (+ (* b (field p N)) n)) acc)))))

;;; =========================================================================
;;; 3. FP16 Strict Tile GEMM, Gate+Up Packing, and Strict Fused Gate+Up SwiGLU
;;; =========================================================================

(def (%f16-strict-tile-k-stmts)
  (gpu-dsl-stmts #f
    (unroll-for half_group 2
      (array-decl float lo 8)
      (array-decl float hi 8)
      (unroll-for z 8 (set! (ref lo z) 0.0) (set! (ref hi z) 0.0))
      (for (decl uint k (* 2 (+ (% lane 16) (* 16 half_group)))) (< k k4) (+= k 64)
        (array-decl float4 w0 4)
        (array-decl float4 w1 4)
        (unroll-for j 4
          (decl uint w (+ (* j k4) k))
          (set! (ref w0 j) (call float4 (ref W w)))
          (set! (ref w1 j) (call float4 (ref W (+ w 1)))))
        (unroll-for i 2
          (decl uint a (+ (* i next_row) k))
          (decl float4 a0 (ref A a))
          (decl float4 a1 (ref A (+ a 1)))
          (unroll-for j 4
            (decl float4 u (* a0 (ref w0 j)))
            (decl float4 v (* a1 (ref w1 j)))
            (+= (ref lo (+ (* i 4) j)) (+ (+ (field u x) (field u y)) (+ (field u z) (field u w))))
            (+= (ref hi (+ (* i 4) j)) (+ (+ (field v x) (field v y)) (+ (field v z) (field v w)))))))
      (for (decl uint i 0) (< i 2) (++ i)
        (for (decl uint j 0) (< j 4) (++ j)
          (set! (ref partial (+ (* half_group 8) (* i 4) j))
                (+ (ref lo (+ (* i 4) j)) (ref hi (+ (* i 4) j)))))))))

(def (stage-msl-gemm-f16-strict-tile (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "gemm_f16_strict_tile" "kont_msl_gemm_f16_strict_tile" dim
    (list +gemm-params-cst+)
    '(((device const float4*) A (buffer 0))
      ((device const half4*) W (buffer 1))
      ((device float*) C (buffer 2))
      ((constant GemmParams&) p (buffer 3))
      (uint2 group threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup)
      (uint sg simdgroup_index_in_threadgroup))
    (gpu-dsl-stmts #f
      (const-decl uint row (* (field group y) 2))
      (const-decl uint column (+ (* (field group x) 32) (* sg 8) (* (/ lane 16) 4)))
      (const-decl uint k4 (/ (field p K) 4))
      (+= A (* row k4))
      (+= W (* column k4))
      (const-decl uint next_row (?: (< (+ row 1) (field p B)) k4 0))
      (array-decl float partial 16)
      ,@(%f16-strict-tile-k-stmts)
      (unroll-for i 2
        (unroll-for j 4
          (decl float sum (+ (ref partial (+ (* i 4) j)) (ref partial (+ 8 (* i 4) j))))
          (+= sum (call simd_shuffle_down sum 8))
          (+= sum (call simd_shuffle_down sum 4))
          (+= sum (call simd_shuffle_down sum 2))
          (+= sum (call simd_shuffle_down sum 1))
          (when (and (== (% lane 16) 0) (< (+ row i) (field p B)))
            (set! (ref C (+ (* (+ row i) (field p N)) column j)) sum)))))))

(def (stage-msl-pack-gate-up (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "pack_gate_up" "kont_msl_pack_gate_up" dim '()
    '(((device const half4*) gate (buffer 0))
      ((device const half4*) up (buffer 1))
      ((device half4*) packed (buffer 2))
      (uint tid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (const-decl uint k (% tid 224))
      (const-decl uint column (* 2 (/ tid 224)))
      (const-decl uint tile (+ (* (* (/ column 16) 16) 224) (* (* (/ k 32) 16) 32)))
      (const-decl uint offset (+ tile (* (% column 16) 32) (% k 32)))
      (set! (ref packed offset) (ref gate tid))
      (set! (ref packed (+ offset 32)) (ref up tid)))))

(def (%gate-up-strict-k-stmts)
  (gpu-dsl-stmts #f
    (unroll-for quarter 4
      (array-decl float lo 8)
      (array-decl float hi 8)
      (unroll-for z 8 (set! (ref lo z) 0.0) (set! (ref hi z) 0.0))
      (for (decl uint k (* 2 (+ (% lane 8) (* 8 quarter)))) (< k k4) (+= k 64)
        (array-decl float4 w0 4)
        (array-decl float4 w1 4)
        (unroll-for j 4
          (decl uint w (+ (* (* (/ k 32) 16) 32) (* (% (+ column j) 16) 32) (% k 32)))
          (set! (ref w0 j) (call float4 (ref packed w)))
          (set! (ref w1 j) (call float4 (ref packed (+ w 1)))))
        (unroll-for i 2
          (decl uint a (+ (* (call min i (- (- (field p B) 1) row)) k4) k))
          (decl float4 a0 (ref A a))
          (decl float4 a1 (ref A (+ a 1)))
          (unroll-for j 4
            (decl float4 u (* a0 (ref w0 j)))
            (decl float4 v (* a1 (ref w1 j)))
            (+= (ref lo (+ (* i 4) j)) (+ (+ (field u x) (field u y)) (+ (field u z) (field u w))))
            (+= (ref hi (+ (* i 4) j)) (+ (+ (field v x) (field v y)) (+ (field v z) (field v w)))))))
      (for (decl uint i 0) (< i 2) (++ i)
        (for (decl uint j 0) (< j 4) (++ j)
          (set! (ref partial (+ (* quarter 8) (* i 4) j))
                (+ (ref lo (+ (* i 4) j)) (ref hi (+ (* i 4) j)))))))))

(def (stage-msl-gate-up-strict (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "gate_up_strict" "kont_msl_gate_up_strict" dim
    (list +gemm-params-cst+)
    '(((device const float4*) A (buffer 0))
      ((device const half4*) packed (buffer 1))
      ((device float*) C (buffer 2))
      ((constant GemmParams&) p (buffer 3))
      (uint2 group threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup)
      (uint sg simdgroup_index_in_threadgroup))
    (gpu-dsl-stmts #f
      (const-decl uint row (* (field group y) 2))
      (const-decl uint column (+ (* (field group x) 64) (* (+ (* sg 4) (/ lane 8)) 4)))
      (const-decl uint k4 (/ (field p K) 4))
      (+= A (* row k4))
      (+= packed (* (* (/ column 16) 16) k4))
      (array-decl float partial 32)
      ,@(%gate-up-strict-k-stmts)
      (unroll-for i 2
        (decl float gate 0.0)
        (unroll-for j 4
          (decl float sum
                (+ (+ (ref partial (+ 0 (* i 4) j)) (ref partial (+ 16 (* i 4) j)))
                   (+ (ref partial (+ 8 (* i 4) j)) (ref partial (+ 24 (* i 4) j)))))
          (+= sum (call simd_shuffle_down sum 4))
          (+= sum (call simd_shuffle_down sum 2))
          (+= sum (call simd_shuffle_down sum 1))
          (if (== (bit-and j 1) 0)
            ((set! gate sum))
            ((when (and (== (% lane 8) 0) (< (+ row i) (field p B)))
               (set! (ref C (+ (* (+ row i) (field p N)) (/ (+ column j) 2)))
                     (* (/ gate (+ 1.0 (expf (neg gate)))) sum))))))))))

;;; =========================================================================
;;; 4. Cross-Kernel 0-ULP Q4_0 simdgroup_matrix Family (8x32..64x64)
;;; =========================================================================

(def +q4-gemm-params-sig+
  '(((device const float*) A (buffer 0))
    ((device const uchar*) W_q4 (buffer 1))
    ((device float*) C (buffer 2))
    ((constant Q4GemmParams&) p (buffer 3))
    (uint2 tgid threadgroup_position_in_grid)
    (uint tid thread_index_in_threadgroup)
    (uint sg simdgroup_index_in_threadgroup)))

;; Parametric Scheme replacement for `q4_load_a_chunks<N_CHUNKS, STEP>`.
(def (%q4-load-a-chunks-stmts (n-chunks : :fixnum) (step : :fixnum))
  (gpu-dsl-stmts #f
    (scope
      (decl ulong k_base (shl blk0 5))
      (decl (device const float*) ap (+ A (* (call ulong bg) (call ulong (field p K))) k_base))
      (unroll-for c_idx ,n-chunks
        (decl uint off (+ ca0 (* c_idx (u ,step))))
        (set! (deref-cast (threadgroup half4*) (+ (addr (ref2 sA r_a 0)) off))
              (?: (and valid_a (< (+ k_base (call ulong off)) (call ulong (field p K))))
                  (call q4_clamp_h4 (deref-cast (device const float4*) (+ ap off)))
                  (call half4 (half 0.0))))))))

;; Parametric Scheme replacement for `q4_mma_2x4<BM>`.
(def (%q4-mma-2x4-stmts)
  (gpu-dsl-stmts #f
    (for (decl uint ks 0) (< ks 64) (+= ks 8)
      (array-decl simdgroup_half8x8 a_m 2)
      (array-decl simdgroup_half8x8 w_m 4)
      (call-stmt simdgroup_load (ref a_m 0) (addr (ref2 sA (+ sg_m 0) ks)) 72)
      (call-stmt simdgroup_load (ref a_m 1) (addr (ref2 sA (+ sg_m 8) ks)) 72)
      (unroll-for j 4
        (call-stmt simdgroup_load (ref w_m j) (addr (ref2 sW (+ sg_n (* j 8)) ks)) 72 (call ulong2 0 0) true))
      (unroll-for i 2
        (unroll-for j 4
          (call-stmt simdgroup_multiply_accumulate (ref c (+ (* i 4) j)) (ref a_m i) (ref w_m j) (ref c (+ (* i 4) j))))))))

;; Parametric Scheme replacement for `q4_store_2x4`.
(def (%q4-store-2x4-stmts dst-expr n-off-expr (ldc : :fixnum))
  (gpu-dsl-stmts #f
    (unroll-for i 2
      (unroll-for j 4
        (call-stmt simdgroup_store (ref c (+ (* i 4) j))
                   (+ ,dst-expr (* (+ sg_m (* i 8)) (u ,ldc)) ,n-off-expr (* j 8))
                   (u ,ldc))))))

;; Shared Q4_0 AMX pointer & thread-tile coordinate setup.
(def (%q4-amx-setup-stmts (a-sh : :fixnum) (a-mask : :fixnum) (w-u2? : :boolean))
  (if w-u2?
    (gpu-dsl-stmts #f
      (decl ulong nb (call ulong (shr (field p K) 5)))
      (decl (device const uint2*) q2 (cast (device const uint2*) W_q4))
      (decl (device const half*)  sc (cast (device const half*) (+ W_q4 (field p qs_offset_bytes))))
      (decl uint r_a (shr tid (u ,a-sh)))
      (decl uint ca0 (shl (bit-and tid (u ,a-mask)) 2))
      (decl uint bg (+ b0 r_a))
      (decl bool valid_a (< bg (field p B)))
      (decl uint r_w (shr tid 2))
      (decl uint bi (bit-and (shr tid 1) 1))
      (decl uint hi (bit-and tid 1))
      (decl uint ng (+ n0 r_w))
      (decl bool valid_w (< ng (field p N))))
    (gpu-dsl-stmts #f
      (decl ulong nb (call ulong (shr (field p K) 5)))
      (decl (device const uint4*) qw (cast (device const uint4*) W_q4))
      (decl (device const half*)  sc (cast (device const half*) (+ W_q4 (field p qs_offset_bytes))))
      (decl uint r_a (shr tid (u ,a-sh)))
      (decl uint ca0 (shl (bit-and tid (u ,a-mask)) 2))
      (decl uint bg (+ b0 r_a))
      (decl bool valid_a (< bg (field p B)))
      (decl uint r_w (shr tid 1))
      (decl uint bi (bit-and tid 1))
      (decl uint ng (+ n0 r_w))
      (decl bool valid_w (< ng (field p N))))))

(def (stage-msl-gemm-q4-0ulp-8x32 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "gemm_q4_0ulp_8x32" "kont_msl_gemm_q4_0ulp_8x32" dim
    (cons +q4-gemm-params-cst+ +q4-core-helpers-cst+)
    +q4-gemm-params-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 8))
      (decl uint n0 (* (field tgid x) 32))
      (tg-array2 half sA 8 72)
      (tg-array2 half sW 32 72)
      (decl simdgroup_float8x8 acc (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl uint sg_n (* sg 8))
      ,@(%q4-amx-setup-stmts 4 15 #t)
      (for (decl ulong blk0 (ul 0)) (< blk0 nb) (+= blk0 (ul 2))
        ,@(%q4-load-a-chunks-stmts 1 64)
        (call-stmt q4_load_w_u2 q2 sc ng nb (+ blk0 (call ulong bi)) hi valid_w
                   (cast (threadgroup half4*) (addr (ref2 sW r_w (+ (shl bi 5) (shl hi 4))))))
        (tg-barrier)
        (for (decl uint ks 0) (< ks 64) (+= ks 8)
          (decl simdgroup_half8x8 a_m)
          (decl simdgroup_half8x8 w_m)
          (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 72)
          (call-stmt simdgroup_load w_m (addr (ref2 sW sg_n ks)) 72 (call ulong2 0 0) true)
          (call-stmt simdgroup_multiply_accumulate acc a_m w_m acc))
        (tg-barrier))
      (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
      (call-stmt simdgroup_store acc (+ sOut sg_n) 32)
      (tg-barrier)
      (decl uint ro (shr tid 4))
      (decl uint co (shl (bit-and tid 15) 1))
      (when (< (+ b0 ro) (field p B))
        (when (< (+ n0 co) (field p N))
          (set! (ref C (+ (* (call ulong (+ b0 ro)) (call ulong (field p N))) (call ulong (+ n0 co))))
                (ref sOut (+ (* ro 32) co))))
        (when (< (+ n0 co 1) (field p N))
          (set! (ref C (+ (* (call ulong (+ b0 ro)) (call ulong (field p N))) (call ulong (+ n0 co 1))))
                (ref sOut (+ (* ro 32) co 1))))))))

(def (stage-msl-gemm-q4-0ulp-8x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "gemm_q4_0ulp_8x64" "kont_msl_gemm_q4_0ulp_8x64" dim
    (cons +q4-gemm-params-cst+ +q4-core-helpers-cst+)
    +q4-gemm-params-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 8))
      (decl uint n0 (* (field tgid x) 64))
      (tg-array2 half sA 8 72)
      (tg-array2 half sW 64 72)
      (decl simdgroup_float8x8 c0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl uint sg_n (* sg 16))
      ,@(%q4-amx-setup-stmts 4 15 #f)
      (for (decl ulong blk0 (ul 0)) (< blk0 nb) (+= blk0 (ul 2))
        ,@(%q4-load-a-chunks-stmts 1 64)
        (call-stmt q4_load_w_u4 qw sc ng nb (+ blk0 (call ulong bi)) valid_w
                   (cast (threadgroup half4*) (addr (ref2 sW r_w (shl bi 5)))))
        (tg-barrier)
        (for (decl uint ks 0) (< ks 64) (+= ks 8)
          (decl simdgroup_half8x8 a_m)
          (decl simdgroup_half8x8 w0)
          (decl simdgroup_half8x8 w1)
          (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 72)
          (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks)) 72 (call ulong2 0 0) true)
          (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks)) 72 (call ulong2 0 0) true)
          (call-stmt simdgroup_multiply_accumulate c0 a_m w0 c0)
          (call-stmt simdgroup_multiply_accumulate c1 a_m w1 c1))
        (tg-barrier))
      (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
      (call-stmt simdgroup_store c0 (+ sOut sg_n 0) 64)
      (call-stmt simdgroup_store c1 (+ sOut sg_n 8) 64)
      (tg-barrier)
      (when valid_a
        (decl uint ng0 (+ n0 ca0))
        (for (decl uint j 0) (< j 4) (++ j)
          (when (< (+ ng0 j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ ng0 j))))
                  (ref sOut (+ (* r_a 64) ca0 j)))))))))

(def (stage-msl-gemm-q4-0ulp-16x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "gemm_q4_0ulp_16x64" "kont_msl_gemm_q4_0ulp_16x64" dim
    (cons +q4-gemm-params-cst+ +q4-core-helpers-cst+)
    +q4-gemm-params-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 16))
      (decl uint n0 (* (field tgid x) 64))
      (tg-array2 half sA 16 72)
      (tg-array2 half sW 64 72)
      (array-decl simdgroup_float8x8 c 4)
      (unroll-for j 4 (set! (ref c j) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
      (decl uint sg_m (* (shr sg 1) 8))
      (decl uint sg_n (* (bit-and sg 1) 32))
      ,@(%q4-amx-setup-stmts 3 7 #f)
      (for (decl ulong blk0 (ul 0)) (< blk0 nb) (+= blk0 (ul 2))
        ,@(%q4-load-a-chunks-stmts 2 32)
        (call-stmt q4_load_w_u4 qw sc ng nb (+ blk0 (call ulong bi)) valid_w
                   (cast (threadgroup half4*) (addr (ref2 sW r_w (shl bi 5)))))
        (tg-barrier)
        (for (decl uint ks 0) (< ks 64) (+= ks 8)
          (decl simdgroup_half8x8 a_m)
          (decl simdgroup_half8x8 w_m)
          (call-stmt simdgroup_load a_m (addr (ref2 sA sg_m ks)) 72)
          (unroll-for j 4
            (call-stmt simdgroup_load w_m (addr (ref2 sW (+ sg_n (* j 8)) ks)) 72 (call ulong2 0 0) true)
            (call-stmt simdgroup_multiply_accumulate (ref c j) a_m w_m (ref c j))))
        (tg-barrier))
      (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
      (unroll-for j 4 (call-stmt simdgroup_store (ref c j) (+ sOut (* sg_m 64) sg_n (* j 8)) 64))
      (tg-barrier)
      (when valid_a
        (decl uint ng0 (+ n0 ca0))
        (for (decl uint j 0) (< j 4) (++ j)
          (when (< (+ ng0 j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ ng0 j))))
                  (ref sOut (+ (* r_a 64) ca0 j))))
          (when (< (+ ng0 32 j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ ng0 32 j))))
                  (ref sOut (+ (* r_a 64) ca0 32 j)))))))))

(def (stage-msl-gemm-q4-0ulp-32x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "gemm_q4_0ulp_32x64" "kont_msl_gemm_q4_0ulp_32x64" dim
    (cons +q4-gemm-params-cst+ +q4-core-helpers-cst+)
    +q4-gemm-params-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 32))
      (decl uint n0 (* (field tgid x) 64))
      (tg-array2 half sA 32 72)
      (tg-array2 half sW 64 72)
      (array-decl simdgroup_float8x8 c 8)
      (unroll-for idx 8 (set! (ref c idx) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
      (decl uint sg_m (* (shr sg 1) 16))
      (decl uint sg_n (* (bit-and sg 1) 32))
      ,@(%q4-amx-setup-stmts 2 3 #f)
      (for (decl ulong blk0 (ul 0)) (< blk0 nb) (+= blk0 (ul 2))
        ,@(%q4-load-a-chunks-stmts 4 16)
        (call-stmt q4_load_w_u4 qw sc ng nb (+ blk0 (call ulong bi)) valid_w
                   (cast (threadgroup half4*) (addr (ref2 sW r_w (shl bi 5)))))
        (tg-barrier)
        ,@(%q4-mma-2x4-stmts)
        (tg-barrier))
      (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
      ,@(%q4-store-2x4-stmts (c-ident 'sOut) (c-ident 'sg_n) 64)
      (tg-barrier)
      (when valid_a
        (for (decl uint p4 0) (< p4 4) (++ p4)
          (decl uint col (+ ca0 (* p4 16)))
          (decl uint ng_out (+ n0 col))
          (for (decl uint j 0) (< j 4) (++ j)
            (when (< (+ ng_out j) (field p N))
              (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ ng_out j))))
                    (ref sOut (+ (* r_a 64) col j))))))))))

(def (stage-msl-gemm-q4-0ulp-64x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%gc-finalize "gemm_q4_0ulp_64x64" "kont_msl_gemm_q4_0ulp_64x64" dim
    (cons +q4-gemm-params-cst+ +q4-core-helpers-cst+)
    +q4-gemm-params-sig+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 64))
      (decl uint n0 (* (field tgid x) 64))
      (tg-array2 half sA 64 72)
      (tg-array2 half sW 64 72)
      (array-decl simdgroup_float8x8 c 8)
      (unroll-for idx 8 (set! (ref c idx) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
      (decl uint sg_m (* (shr sg 1) 16))
      (decl uint sg_n (* (bit-and sg 1) 32))
      ,@(%q4-amx-setup-stmts 2 3 #t)
      (for (decl ulong blk0 (ul 0)) (< blk0 nb) (+= blk0 (ul 2))
        ,@(%q4-load-a-chunks-stmts 4 16)
        (call-stmt q4_load_w_u2 q2 sc ng nb (+ blk0 (call ulong bi)) hi valid_w
                   (cast (threadgroup half4*) (addr (ref2 sW r_w (+ (shl bi 5) (shl hi 4))))))
        (tg-barrier)
        ,@(%q4-mma-2x4-stmts)
        (tg-barrier))
      (decl (threadgroup float*) outL (cast (threadgroup float*) (addr (ref2 sA 0 0))))
      (decl (threadgroup float*) outR (cast (threadgroup float*) (addr (ref2 sW 0 0))))
      (decl (threadgroup float*) out_dst (?: (== sg_n 0) outL outR))
      ,@(%q4-store-2x4-stmts (c-ident 'out_dst) (gpu-dsl-expr #f 0) 32)
      (tg-barrier)
      (when valid_a
        (decl uint c0 (+ n0 ca0))
        (for (decl uint j 0) (< j 4) (++ j)
          (when (< (+ c0 j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ c0 j))))
                  (ref outL (+ (* r_a 32) ca0 j))))
          (when (< (+ c0 16 j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ c0 16 j))))
                  (ref outL (+ (* r_a 32) ca0 16 j))))
          (when (< (+ c0 32 j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ c0 32 j))))
                  (ref outR (+ (* r_a 32) ca0 j))))
          (when (< (+ c0 48 j) (field p N))
            (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ c0 48 j))))
                  (ref outR (+ (* r_a 32) ca0 16 j)))))))))

(def (emit-gemm-core-kernels) => :list
  (list
    (cons (stage-msl-embed-gather)         "kont_msl_embed_gather")
    (cons (stage-msl-embed-gather-f16)     "kont_msl_embed_gather_f16")
    (cons (stage-msl-embed-gather-q4)      "kont_msl_embed_gather_q4")
    (cons (stage-msl-f32-to-f16)           "kont_msl_f32_to_f16")
    (cons (stage-msl-rmsnorm-0ulp)         "kont_msl_rmsnorm_0ulp")
    (cons (stage-msl-gemm-0ulp)            "kont_msl_gemm_0ulp")
    (cons (stage-msl-gemv-f16-0ulp)        "kont_msl_gemv_f16_0ulp")
    (cons (stage-msl-gemm-f16-strict-tile) "kont_msl_gemm_f16_strict_tile")
    (cons (stage-msl-pack-gate-up)         "kont_msl_pack_gate_up")
    (cons (stage-msl-gate-up-strict)       "kont_msl_gate_up_strict")
    (cons (stage-msl-gemm-q4-0ulp-8x32)    "kont_msl_gemm_q4_0ulp_8x32")
    (cons (stage-msl-gemm-q4-0ulp-8x64)    "kont_msl_gemm_q4_0ulp_8x64")
    (cons (stage-msl-gemm-q4-0ulp-16x64)   "kont_msl_gemm_q4_0ulp_16x64")
    (cons (stage-msl-gemm-q4-0ulp-32x64)   "kont_msl_gemm_q4_0ulp_32x64")
    (cons (stage-msl-gemm-q4-0ulp-64x64)   "kont_msl_gemm_q4_0ulp_64x64")))
