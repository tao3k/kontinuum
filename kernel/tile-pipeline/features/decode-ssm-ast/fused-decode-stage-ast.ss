;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL P3 0-ULP Fused `Gate + Up + SwiGLU` Kernels
;;; (`kernel/tile-pipeline/features/decode-ssm-ast/fused-decode-stage-ast.ss`, ADR-0006 / ADR-0008 / ADR-0071):
;;;   Single-source replacement for `csrc/backends/metal/shaders_fused_p3.h`
;;;   covering all 4 FP16 and Q4_0 fused `Gate + Up + SwiGLU` `simdgroup_matrix`
;;;   kernels with literal `memcmp == 0` parity:
;;;     1. `kont_msl_fused_gate_up_swiglu_f16_8x32`
;;;     2. `kont_msl_fused_gate_up_swiglu_f16_16x32`
;;;     3. `kont_msl_fused_gate_up_swiglu_q4_8x32`
;;;     4. `kont_msl_fused_gate_up_swiglu_q4_32x32`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core)

(export stage-msl-fused-gate-up-swiglu-f16-8x32
        stage-msl-fused-gate-up-swiglu-f16-16x32
        stage-msl-fused-gate-up-swiglu-q4-8x32
        stage-msl-fused-gate-up-swiglu-q4-32x32
        stage-fused-p3-kernel-entries
        emit-fused-p3-msl)

(def (%fp3-finalize (op : :string) (fn-name : :string) (dim : :fixnum)
                    (params : :list) (body : :list))
  => staged-msl-kernel
  (let ((cst (gpu-dsl-unit msl #f
               (include <metal_stdlib>)
               (using metal)
               (kernel ,fn-name ,params ,@body))))
    (c-tree-validate! cst)
    (let ((sram (c-tree-static-sram-bytes cst))
          (viols (c-tree-audit-0ulp-report cst)))
      (when (fx> sram 32768)
        (error "fused-p3-ast exceeded 32KB TG SRAM ceiling" fn-name sram))
      (unless (null? viols)
        (error "fused-p3-ast failed Audit0ULP check" fn-name viols))
      (let* ((src (c-tree->string cst))
             (dig (number->string (msl-string-fnv64 src) 16)))
        (make-staged-msl-kernel op fn-name dim sram dig
                                (string-append fn-name "-" dig)
                                src (list 'c-unit cst) #t)))))

;;; =========================================================================
;;; 1. Shared FP16 & Q4_0 Staging / MMA Micro-Combinators
;;; =========================================================================

(def (%init-acc-stmts (names : :list))
  (map (lambda (nm)
         (gpu-dsl-stmt #f
           (decl simdgroup_float8x8 ,nm (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))))
       names))

(def (%f16-load-w-stmts (w-sym : :symbol))
  (let ((w (c-ident w-sym)))
    (gpu-dsl-stmts #f
      (if (and valid_w (< (+ k_base cw0 15) (field p K)))
        ((decl (device const half*) wp (+ ,w (* (call ulong ng) (call ulong (field p K))) (call ulong (+ k_base cw0))))
         (set! (deref-cast (threadgroup float4*) (addr (ref2 sW r_w (+ cw0 0))))  (call float4 (deref-cast (device const half4*) (+ wp 0))))
         (set! (deref-cast (threadgroup float4*) (addr (ref2 sW r_w (+ cw0 4))))  (call float4 (deref-cast (device const half4*) (+ wp 4))))
         (set! (deref-cast (threadgroup float4*) (addr (ref2 sW r_w (+ cw0 8))))  (call float4 (deref-cast (device const half4*) (+ wp 8))))
         (set! (deref-cast (threadgroup float4*) (addr (ref2 sW r_w (+ cw0 12)))) (call float4 (deref-cast (device const half4*) (+ wp 12)))))
        ((for (decl uint j 0) (< j 16) (++ j)
           (set! (ref2 sW r_w (+ cw0 j))
                 (?: (and valid_w (< (+ k_base cw0 j) (field p K)))
                     (call float (ref ,w (+ (* (call ulong ng) (call ulong (field p K))) (call ulong (+ k_base cw0 j)))))
                     0.0))))))))

(def (%f16-8x32-mma-pass (acc-sym : :symbol))
  (let ((acc (c-ident acc-sym)))
    (gpu-dsl-stmts #f
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 64) (+= ks 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 w_m)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 68)
        (call-stmt simdgroup_load w_m (addr (ref2 sW sg_n ks)) 68 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate ,acc a_m w_m ,acc)))))

(def (%f16-16x32-mma-pass (c0-sym : :symbol) (c1-sym : :symbol))
  (let ((c0 (c-ident c0-sym)) (c1 (c-ident c1-sym)))
    (gpu-dsl-stmts #f
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 64) (+= ks 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 w0)
        (decl simdgroup_float8x8 w1)
        (call-stmt simdgroup_load a_m (addr (ref2 sA sg_m ks)) 68)
        (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks)) 68 (call ulong2 0 0) true)
        (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks)) 68 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate ,c0 a_m w0 ,c0)
        (call-stmt simdgroup_multiply_accumulate ,c1 a_m w1 ,c1)))))

(def (%q4-load-w-stmts (q2-sym : :symbol) (sc-sym : :symbol))
  (let ((q2 (c-ident q2-sym)) (sc (c-ident sc-sym)))
    (gpu-dsl-stmts #f
      (if (and valid_w (< blk nb))
        ((decl ulong idx (+ (* (call ulong ng) nb) blk))
         (decl uint2 w (ref ,q2 (+ (* idx (ul 2)) (call ulong hi))))
         (decl half d (ref ,sc idx))
         (call-stmt q4_unpack_h4 (field w x) d (+ dst 0))
         (call-stmt q4_unpack_h4 (field w y) d (+ dst 2)))
        ((set! (ref dst 0) (call half4 (half 0.0)))
         (set! (ref dst 1) (call half4 (half 0.0)))
         (set! (ref dst 2) (call half4 (half 0.0)))
         (set! (ref dst 3) (call half4 (half 0.0))))))))

(def (%q4-8x32-mma-pass (acc-sym : :symbol))
  (let ((acc (c-ident acc-sym)))
    (gpu-dsl-stmts #f
      (for (decl uint ks 0) (< ks 64) (+= ks 8)
        (decl simdgroup_half8x8 a_m)
        (decl simdgroup_half8x8 w_m)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 72)
        (call-stmt simdgroup_load w_m (addr (ref2 sW sg_n ks)) 72 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate ,acc a_m w_m ,acc)))))

(def (%q4-32x32-mma-pass (a00 : :symbol) (a01 : :symbol) (a10 : :symbol) (a11 : :symbol))
  (let ((c00 (c-ident a00)) (c01 (c-ident a01)) (c10 (c-ident a10)) (c11 (c-ident a11)))
    (gpu-dsl-stmts #f
      (for (decl uint ks 0) (< ks 64) (+= ks 8)
        (decl simdgroup_half8x8 a0) (decl simdgroup_half8x8 a1)
        (decl simdgroup_half8x8 w0) (decl simdgroup_half8x8 w1)
        (call-stmt simdgroup_load a0 (addr (ref2 sA (+ sg_m 0) ks)) 72)
        (call-stmt simdgroup_load a1 (addr (ref2 sA (+ sg_m 8) ks)) 72)
        (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks)) 72 (call ulong2 0 0) true)
        (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks)) 72 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate ,c00 a0 w0 ,c00)
        (call-stmt simdgroup_multiply_accumulate ,c01 a0 w1 ,c01)
        (call-stmt simdgroup_multiply_accumulate ,c10 a1 w0 ,c10)
        (call-stmt simdgroup_multiply_accumulate ,c11 a1 w1 ,c11)))))

;;; =========================================================================
;;; 2. FP16 Fused `Gate + Up + SwiGLU` Kernels (`8x32` & `16x32`)
;;; =========================================================================

(def +p3-f16-params+
  '(((device const float*) A (buffer 0))
    ((device const half*) W_gate (buffer 1))
    ((device const half*) W_up (buffer 2))
    ((device float*) HB (buffer 3))
    ((constant GemmParams&) p (buffer 4))
    (uint2 tgid threadgroup_position_in_grid)
    (uint tid thread_index_in_threadgroup)
    (uint sg simdgroup_index_in_threadgroup)))

(def +p3-q4-params+
  '(((device const float*) A (buffer 0))
    ((device const uchar*) W_gate (buffer 1))
    ((device const uchar*) W_up (buffer 2))
    ((device float*) HB (buffer 3))
    ((constant Q4GemmParams&) p (buffer 4))
    (uint2 tgid threadgroup_position_in_grid)
    (uint tid thread_index_in_threadgroup)
    (uint sg simdgroup_index_in_threadgroup)))

(def (stage-msl-fused-gate-up-swiglu-f16-8x32) => staged-msl-kernel
  (%fp3-finalize "fused_gate_up_swiglu_f16_8x32" "kont_msl_fused_gate_up_swiglu_f16_8x32" 4096
    +p3-f16-params+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 8))
      (decl uint n0 (* (field tgid x) 32))
      (tg-array2 float sA 8 68)
      (tg-array2 float sW 32 68)
      ,@(%init-acc-stmts '(acc_g acc_u))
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
          (if (< (+ k_base ca0 3) (field p K))
            ((set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_a ca0)))
                   (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field p K))) (call ulong (+ k_base ca0))))))
            ((for (decl uint j 0) (< j 4) (++ j)
               (set! (ref2 sA r_a (+ ca0 j))
                     (?: (< (+ k_base ca0 j) (field p K))
                         (ref A (+ (* (call ulong bg) (call ulong (field p K))) (call ulong (+ k_base ca0 j))))
                         0.0))))))
        ,@(%f16-load-w-stmts 'W_gate)
        (tg-barrier)
        ,@(%f16-8x32-mma-pass 'acc_g)
        (tg-barrier)
        ,@(%f16-load-w-stmts 'W_up)
        (tg-barrier)
        ,@(%f16-8x32-mma-pass 'acc_u)
        (tg-barrier))
      (decl (threadgroup float*) sGate (addr (ref2 sW 0 0)))
      (decl (threadgroup float*) sUp (+ sGate 256))
      (call-stmt simdgroup_store acc_g (+ sGate sg_n) 32)
      (call-stmt simdgroup_store acc_u (+ sUp sg_n) 32)
      (tg-barrier)
      (when valid_a
        (decl uint co (shl (bit-and tid 15) 1))
        (when (< (+ n0 co) (field p N))
          (decl float g (ref sGate (+ (* r_a 32) co)))
          (decl float u (ref sUp (+ (* r_a 32) co)))
          (set! (ref HB (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 co))))
                (* (/ g (+ 1.0 (expf (neg g)))) u)))
        (when (< (+ n0 co 1) (field p N))
          (decl float g (ref sGate (+ (* r_a 32) co 1)))
          (decl float u (ref sUp (+ (* r_a 32) co 1)))
          (set! (ref HB (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 co 1))))
                (* (/ g (+ 1.0 (expf (neg g)))) u)))))))

(def (stage-msl-fused-gate-up-swiglu-f16-16x32) => staged-msl-kernel
  (%fp3-finalize "fused_gate_up_swiglu_f16_16x32" "kont_msl_fused_gate_up_swiglu_f16_16x32" 4096
    +p3-f16-params+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 16))
      (decl uint n0 (* (field tgid x) 32))
      (tg-array2 float sA 16 68)
      (tg-array2 float sW 32 68)
      ,@(%init-acc-stmts '(g0 g1 u0 u1))
      (decl uint sg_m (* (shr sg 1) 8))
      (decl uint sg_n (* (bit-and sg 1) 16))
      (decl uint r_a (shr tid 3))
      (decl uint ca0 (shl (bit-and tid 7) 3))
      (decl uint bg (+ b0 r_a))
      (decl bool valid_a (< bg (field p B)))
      (decl uint r_w (shr tid 2))
      (decl uint cw0 (shl (bit-and tid 3) 4))
      (decl uint ng (+ n0 r_w))
      (decl bool valid_w (< ng (field p N)))
      (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 64)
        (if (and valid_a (< (+ k_base ca0 7) (field p K)))
          ((decl (device const float*) ap (+ A (* (call ulong bg) (call ulong (field p K))) (call ulong (+ k_base ca0))))
           (set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_a (+ ca0 0)))) (deref-cast (device const float4*) (+ ap 0)))
           (set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_a (+ ca0 4)))) (deref-cast (device const float4*) (+ ap 4))))
          ((for (decl uint j 0) (< j 8) (++ j)
             (set! (ref2 sA r_a (+ ca0 j))
                   (?: (and valid_a (< (+ k_base ca0 j) (field p K)))
                       (ref A (+ (* (call ulong bg) (call ulong (field p K))) (call ulong (+ k_base ca0 j))))
                       0.0)))))
        ,@(%f16-load-w-stmts 'W_gate)
        (tg-barrier)
        ,@(%f16-16x32-mma-pass 'g0 'g1)
        (tg-barrier)
        ,@(%f16-load-w-stmts 'W_up)
        (tg-barrier)
        ,@(%f16-16x32-mma-pass 'u0 'u1)
        (tg-barrier))
      (decl (threadgroup float*) sGate (addr (ref2 sW 0 0)))
      (decl (threadgroup float*) sUp (+ sGate 512))
      (call-stmt simdgroup_store g0 (+ sGate (* sg_m 32) sg_n 0) 32)
      (call-stmt simdgroup_store g1 (+ sGate (* sg_m 32) sg_n 8) 32)
      (call-stmt simdgroup_store u0 (+ sUp (* sg_m 32) sg_n 0) 32)
      (call-stmt simdgroup_store u1 (+ sUp (* sg_m 32) sg_n 8) 32)
      (tg-barrier)
      (when valid_a
        (decl uint c_off (shl (bit-and tid 7) 2))
        (for (decl uint j 0) (< j 4) (++ j)
          (decl uint c (+ c_off j))
          (when (< (+ n0 c) (field p N))
            (decl float g (ref sGate (+ (* r_a 32) c)))
            (decl float u (ref sUp (+ (* r_a 32) c)))
            (set! (ref HB (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c))))
                  (* (/ g (+ 1.0 (expf (neg g)))) u))))))))

;;; =========================================================================
;;; 3. Q4_0 Fused `Gate + Up + SwiGLU` Kernels (`8x32` & `32x32`)
;;; =========================================================================

(def (stage-msl-fused-gate-up-swiglu-q4-8x32) => staged-msl-kernel
  (%fp3-finalize "fused_gate_up_swiglu_q4_8x32" "kont_msl_fused_gate_up_swiglu_q4_8x32" 4096
    +p3-q4-params+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 8))
      (decl uint n0 (* (field tgid x) 32))
      (tg-array2 half sA 8 72)
      (tg-array2 half sW 32 72)
      ,@(%init-acc-stmts '(acc_g acc_u))
      (decl uint sg_n (* sg 8))
      (decl ulong nb (call ulong (shr (field p K) 5)))
      (decl (device const uint2*) qg2 (cast (device const uint2*) W_gate))
      (decl (device const half*) scg (cast (device const half*) (+ W_gate (field p qs_offset_bytes))))
      (decl (device const uint2*) qu2 (cast (device const uint2*) W_up))
      (decl (device const half*) scu (cast (device const half*) (+ W_up (field p qs_offset_bytes))))
      (decl uint r_a (shr tid 4))
      (decl uint ca0 (shl (bit-and tid 15) 2))
      (decl uint bg (+ b0 r_a))
      (decl bool valid_a (< bg (field p B)))
      (decl uint r_w (shr tid 2))
      (decl uint bi (bit-and (shr tid 1) 1))
      (decl uint hi (bit-and tid 1))
      (decl uint ng (+ n0 r_w))
      (decl bool valid_w (< ng (field p N)))
      (for (decl ulong blk0 (ul 0)) (< blk0 nb) (+= blk0 (ul 2))
        (decl ulong k_base (shl blk0 5))
        (if (and valid_a (< (+ k_base (call ulong ca0)) (call ulong (field p K))))
          ((set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a ca0)))
                 (call q4_clamp_h4 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field p K))) k_base (call ulong ca0))))))
          ((set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a ca0))) (call half4 (half 0.0)))))
        (decl ulong blk (+ blk0 (call ulong bi)))
        (decl (threadgroup half4*) dst (cast (threadgroup half4*) (addr (ref2 sW r_w (+ (shl bi 5) (shl hi 4))))))
        ,@(%q4-load-w-stmts 'qg2 'scg)
        (tg-barrier)
        ,@(%q4-8x32-mma-pass 'acc_g)
        (tg-barrier)
        ,@(%q4-load-w-stmts 'qu2 'scu)
        (tg-barrier)
        ,@(%q4-8x32-mma-pass 'acc_u)
        (tg-barrier))
      (decl (threadgroup float*) sGate (cast (threadgroup float*) (addr (ref2 sW 0 0))))
      (decl (threadgroup float*) sUp (+ sGate 256))
      (call-stmt simdgroup_store acc_g (+ sGate sg_n) 32)
      (call-stmt simdgroup_store acc_u (+ sUp sg_n) 32)
      (tg-barrier)
      (decl uint ro (shr tid 4))
      (decl uint co (shl (bit-and tid 15) 1))
      (when (< (+ b0 ro) (field p B))
        (when (< (+ n0 co) (field p N))
          (decl float g (ref sGate (+ (* ro 32) co)))
          (decl float u (ref sUp (+ (* ro 32) co)))
          (set! (ref HB (+ (* (call ulong (+ b0 ro)) (call ulong (field p N))) (call ulong (+ n0 co))))
                (* (/ g (+ 1.0 (expf (neg g)))) u)))
        (when (< (+ n0 co 1) (field p N))
          (decl float g (ref sGate (+ (* ro 32) co 1)))
          (decl float u (ref sUp (+ (* ro 32) co 1)))
          (set! (ref HB (+ (* (call ulong (+ b0 ro)) (call ulong (field p N))) (call ulong (+ n0 co 1))))
                (* (/ g (+ 1.0 (expf (neg g)))) u)))))))

(def (stage-msl-fused-gate-up-swiglu-q4-32x32) => staged-msl-kernel
  (%fp3-finalize "fused_gate_up_swiglu_q4_32x32" "kont_msl_fused_gate_up_swiglu_q4_32x32" 4096
    +p3-q4-params+
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 32))
      (decl uint n0 (* (field tgid x) 32))
      (tg-array2 half sA 32 72)
      (tg-array2 half sW 32 72)
      ,@(%init-acc-stmts '(g00 g01 g10 g11 u00 u01 u10 u11))
      (decl uint sg_m (* (shr sg 1) 16))
      (decl uint sg_n (* (bit-and sg 1) 16))
      (decl ulong nb (call ulong (shr (field p K) 5)))
      (decl (device const uint2*) qg2 (cast (device const uint2*) W_gate))
      (decl (device const half*) scg (cast (device const half*) (+ W_gate (field p qs_offset_bytes))))
      (decl (device const uint2*) qu2 (cast (device const uint2*) W_up))
      (decl (device const half*) scu (cast (device const half*) (+ W_up (field p qs_offset_bytes))))
      (decl uint r_a (shr tid 2))
      (decl uint ca0 (shl (bit-and tid 3) 4))
      (decl uint bg (+ b0 r_a))
      (decl bool valid_a (< bg (field p B)))
      (decl uint r_w (shr tid 2))
      (decl uint bi (bit-and (shr tid 1) 1))
      (decl uint hi (bit-and tid 1))
      (decl uint ng (+ n0 r_w))
      (decl bool valid_w (< ng (field p N)))
      (for (decl ulong blk0 (ul 0)) (< blk0 nb) (+= blk0 (ul 2))
        (decl ulong k_base (shl blk0 5))
        (if (and valid_a (< (+ k_base (call ulong ca0) (ul 15)) (call ulong (field p K))))
          ((decl (device const float*) ap (+ A (* (call ulong bg) (call ulong (field p K))) k_base (call ulong ca0)))
           (set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a (+ ca0 0))))  (call q4_clamp_h4 (deref-cast (device const float4*) (+ ap 0))))
           (set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a (+ ca0 4))))  (call q4_clamp_h4 (deref-cast (device const float4*) (+ ap 4))))
           (set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a (+ ca0 8))))  (call q4_clamp_h4 (deref-cast (device const float4*) (+ ap 8))))
           (set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a (+ ca0 12)))) (call q4_clamp_h4 (deref-cast (device const float4*) (+ ap 12)))))
          ((for (decl uint j 0) (< j 16) (+= j 4)
             (if (and valid_a (< (+ k_base (call ulong (+ ca0 j))) (call ulong (field p K))))
               ((set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a (+ ca0 j))))
                      (call q4_clamp_h4 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field p K))) k_base (call ulong (+ ca0 j)))))))
               ((set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a (+ ca0 j)))) (call half4 (half 0.0))))))))
        (decl ulong blk (+ blk0 (call ulong bi)))
        (decl (threadgroup half4*) dst (cast (threadgroup half4*) (addr (ref2 sW r_w (+ (shl bi 5) (shl hi 4))))))
        ,@(%q4-load-w-stmts 'qg2 'scg)
        (tg-barrier)
        ,@(%q4-32x32-mma-pass 'g00 'g01 'g10 'g11)
        (tg-barrier)
        ,@(%q4-load-w-stmts 'qu2 'scu)
        (tg-barrier)
        ,@(%q4-32x32-mma-pass 'u00 'u01 'u10 'u11)
        (tg-barrier))
      (decl (threadgroup float*) sGate (cast (threadgroup float*) (addr (ref2 sA 0 0))))
      (decl (threadgroup float*) sUp (cast (threadgroup float*) (addr (ref2 sW 0 0))))
      (call-stmt simdgroup_store g00 (+ sGate (* (+ sg_m 0) 32) sg_n 0) 32)
      (call-stmt simdgroup_store g01 (+ sGate (* (+ sg_m 0) 32) sg_n 8) 32)
      (call-stmt simdgroup_store g10 (+ sGate (* (+ sg_m 8) 32) sg_n 0) 32)
      (call-stmt simdgroup_store g11 (+ sGate (* (+ sg_m 8) 32) sg_n 8) 32)
      (call-stmt simdgroup_store u00 (+ sUp (* (+ sg_m 0) 32) sg_n 0) 32)
      (call-stmt simdgroup_store u01 (+ sUp (* (+ sg_m 0) 32) sg_n 8) 32)
      (call-stmt simdgroup_store u10 (+ sUp (* (+ sg_m 8) 32) sg_n 0) 32)
      (call-stmt simdgroup_store u11 (+ sUp (* (+ sg_m 8) 32) sg_n 8) 32)
      (tg-barrier)
      (when valid_a
        (decl uint c_off (shl (bit-and tid 3) 3))
        (for (decl uint j 0) (< j 8) (++ j)
          (decl uint c (+ c_off j))
          (when (< (+ n0 c) (field p N))
            (decl float g (ref sGate (+ (* r_a 32) c)))
            (decl float u (ref sUp (+ (* r_a 32) c)))
            (set! (ref HB (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 c))))
                  (* (/ g (+ 1.0 (expf (neg g)))) u))))))))

;;; =========================================================================
;;; 4. Module-Level Bundle Entries & Emitter
;;; =========================================================================

(def (stage-fused-p3-kernel-entries) => :list
  (map (lambda (k) (cons k (staged-msl-kernel-fn-name k)))
       (list (stage-msl-fused-gate-up-swiglu-f16-8x32)
             (stage-msl-fused-gate-up-swiglu-f16-16x32)
             (stage-msl-fused-gate-up-swiglu-q4-8x32)
             (stage-msl-fused-gate-up-swiglu-q4-32x32))))

(def (emit-fused-p3-msl) => :string
  (c-tree->string
    (c-translation-unit
      (apply append
        (map (lambda (entry)
               (filter (lambda (n) (c-node-of? n 'KernelDecl))
                       (c-node-children (staged-msl-kernel->c-unit (car entry)))))
             (stage-fused-p3-kernel-entries))))))
