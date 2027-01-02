;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Split-SoA 2-Bit Ternary (`Q2T`) FastCommodity
;;; Direct-A_f16 AMX Metal Kernels (`kernel/tile-pipeline/features/unary-quant-ast/ternary-quant-core-amx-ast.ss`):
;;;   Companion to `q2t-core-ast.ss` completing full 13/13 coverage of
;;;   `csrc/backends/metal/shaders_q2t.h` with all 5 AMX kernels (all C++ SRAM
;;;   unions replaced with explicit zero-overhead `tg-array2` + pointer cast
;;;   aliasing, zero bank conflicts, exact SRAM budgets):
;;;     9.  `kont_msl_q2t_amx_8x64_dirA`                 (16.0 KB SRAM, 4 SGs)
;;;     10. `kont_msl_q2t_amx_64x64_dirA`                (11.0 KB SRAM, 4 SGs)
;;;     11. `kont_msl_q2t_amx_8x16_bk64_1sg`             (2.25 KB SRAM, 1 SG)
;;;     12. `kont_msl_q2t_amx_16x16_bk64_1sg`            (2.25 KB SRAM, 1 SG)
;;;     13. `kont_msl_q2t_amx_fused_swiglu_64x32_dirA`   (11.0 KB SRAM, 4 SGs)
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/ternary-quant-core-ast)

(export stage-msl-q2t-amx-8x64-dirA
        stage-msl-q2t-amx-64x64-dirA
        stage-msl-q2t-amx-1sg
        stage-msl-q2t-amx-fused-swiglu-64x32-dirA)

(def (%q2ta-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%q2ta-finalize op fn-name dim params body)
  (%q2ta-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,+q2t-params-cst+
        ,+q2t-u8-to-h4-cst+
        (kernel ,fn-name ,params ,@body))
      #f)))

;;; 6A. FastCommodity 16.0 KB Direct-A_f16 Q2T AMX 8x64 (BK=128, 4 SGs = 128t)
(def (%q2ta-8x64-kloop-stmts)
  (gpu-dsl-stmts #f
    (for (decl uint blk 0) (< blk nb) (++ blk)
      (decl uint4 w (?: valid_r
                        (ref W_q2t (+ (* (call ulong gr) (call ulong n_u4)) (call ulong (+ (* blk 2) half_blk))))
                        (call uint4 #x55555555)))
      (decl half s (?: valid_r
                       (ref scales (+ (* (call ulong gr) (call ulong nb)) (call ulong blk)))
                       (call half (half 0.0))))
      (decl (threadgroup half4*) dst (cast (threadgroup half4*) (addr (ref2 sB lr (* half_blk 64)))))
      (decl uint x (field w x))
      (set! (ref dst 0)  (* (call q2t_u8_to_h4 x) s))          (set! (ref dst 1)  (* (call q2t_u8_to_h4 (shr x 8)) s))
      (set! (ref dst 2)  (* (call q2t_u8_to_h4 (shr x 16)) s)) (set! (ref dst 3)  (* (call q2t_u8_to_h4 (shr x 24)) s))
      (set! x (field w y))
      (set! (ref dst 4)  (* (call q2t_u8_to_h4 x) s))          (set! (ref dst 5)  (* (call q2t_u8_to_h4 (shr x 8)) s))
      (set! (ref dst 6)  (* (call q2t_u8_to_h4 (shr x 16)) s)) (set! (ref dst 7)  (* (call q2t_u8_to_h4 (shr x 24)) s))
      (set! x (field w z))
      (set! (ref dst 8)  (* (call q2t_u8_to_h4 x) s))          (set! (ref dst 9)  (* (call q2t_u8_to_h4 (shr x 8)) s))
      (set! (ref dst 10) (* (call q2t_u8_to_h4 (shr x 16)) s)) (set! (ref dst 11) (* (call q2t_u8_to_h4 (shr x 24)) s))
      (set! x (field w w))
      (set! (ref dst 12) (* (call q2t_u8_to_h4 x) s))          (set! (ref dst 13) (* (call q2t_u8_to_h4 (shr x 8)) s))
      (set! (ref dst 14) (* (call q2t_u8_to_h4 (shr x 16)) s)) (set! (ref dst 15) (* (call q2t_u8_to_h4 (shr x 24)) s))
      (tg-barrier)
      (const-decl uint k_base (* blk 128))
      (pragma-unroll)
      (for (decl uint kk 0) (< kk 128) (+= kk 8)
        (decl simdgroup_half8x8 ma) (decl simdgroup_half8x8 mb0) (decl simdgroup_half8x8 mb1)
        (call-stmt simdgroup_load ma (+ A_f16 (* (call ulong bm) (call ulong (field p K))) (call ulong (+ k_base kk))) (field p K))
        (call-stmt simdgroup_load mb0 (addr (ref2 sB (+ sg_n 0) kk)) (int 128) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load mb1 (addr (ref2 sB (+ sg_n 8) kk)) (int 128) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_multiply_accumulate acc0 ma mb0 acc0)
        (call-stmt simdgroup_multiply_accumulate acc1 ma mb1 acc1))
      (tg-barrier))))

(def (stage-msl-q2t-amx-8x64-dirA (dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((loop-stmts (%q2ta-8x64-kloop-stmts)))
    (%q2ta-finalize "q2t_amx_8x64_dirA" "kont_ast_q2t_amx_8x64_dirA" dim
      '(((device const half*) A_f16 (buffer 0))
        ((device const uint4*) W_q2t (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q2tParams&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (tg-array2 half sB 64 128)
        (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sB 0 0))))
        (const-decl uint bm (* (field tgid y) 8))
        (const-decl uint bn (* (field tgid x) 64))
        (const-decl uint sg_n (* sgid 16))
        (const-decl uint nb (field p nb))
        (const-decl uint n_u4 (* nb 2))
        (decl (device const half*) scales (+ (cast (device const half*) W_q2t) (field p sc_off_h)))
        (decl simdgroup_float8x8 acc0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
        (decl simdgroup_float8x8 acc1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
        (const-decl uint lr (shr tid 1))
        (const-decl uint half_blk (bit-and tid 1))
        (const-decl uint gr (+ bn lr))
        (const-decl bool valid_r (< gr (field p N)))
        ,@loop-stmts
        (call-stmt simdgroup_store acc0 (+ sOut (+ sg_n 0)) (int 64))
        (call-stmt simdgroup_store acc1 (+ sOut (+ sg_n 8)) (int 64))
        (tg-barrier)
        (for (decl uint idx tid) (< idx (* 8 64)) (+= idx 128)
          (decl uint lm (shr idx 6)) (decl uint ln (bit-and idx 63))
          (decl uint gm (+ bm lm))   (decl uint gn (+ bn ln))
          (when (and (< gm (field p B)) (< gn (field p N)))
            (set! (ref C (+ (* (call ulong gm) (call ulong (field p N))) (call ulong gn)))
                  (ref sOut (+ (* lm 64) ln)))))))))

;;; 6B. FastCommodity 11.0 KB Direct-A_f16 Q2T AMX 64x64 (BK=64, 4 SGs = 128t)
(def (%q2ta-64x64-kloop-stmts)
  (gpu-dsl-stmts #f
    (for (decl uint hblk 0) (< hblk n_hblks) (++ hblk)
      (decl uint blk (shr hblk 1))
      (decl uint2 w (?: valid_r
                        (ref W_q2t (+ (* (call ulong gr) (call ulong n_u2)) (call ulong (+ (* hblk 2) wh))))
                        (call uint2 #x55555555)))
      (decl half s (?: valid_r
                       (ref scales (+ (* (call ulong gr) (call ulong nb)) (call ulong blk)))
                       (call half (half 0.0))))
      (decl (threadgroup half4*) dst (cast (threadgroup half4*) (addr (ref2 sB lr (* wh 32)))))
      (decl uchar4 bx (call-t as_type (uchar4) (field w x)))
      (decl uchar4 by (call-t as_type (uchar4) (field w y)))
      (set! (ref dst 0) (* (ref lut (field bx x)) s)) (set! (ref dst 1) (* (ref lut (field bx y)) s))
      (set! (ref dst 2) (* (ref lut (field bx z)) s)) (set! (ref dst 3) (* (ref lut (field bx w)) s))
      (set! (ref dst 4) (* (ref lut (field by x)) s)) (set! (ref dst 5) (* (ref lut (field by y)) s))
      (set! (ref dst 6) (* (ref lut (field by z)) s)) (set! (ref dst 7) (* (ref lut (field by w)) s))
      (tg-barrier)
      (const-decl uint k_base (* hblk 64))
      (pragma-unroll)
      (for (decl uint kk 0) (< kk 64) (+= kk 8)
        (array-decl simdgroup_half8x8 ma 4)
        (array-decl simdgroup_half8x8 mb 4)
        (unroll-for i 4
          (call-stmt simdgroup_load (ref ma i)
                     (+ A_f16 (* (call ulong (+ (+ bm sg_m) (* i 8))) (call ulong (field p K))) (call ulong (+ k_base kk)))
                     (field p K)))
        (unroll-for j 4
          (call-stmt simdgroup_load (ref mb j)
                     (addr (ref2 sB (+ sg_n (* j 8)) kk)) (int 72) (call ulong2 (int 0) (int 0)) true))
        (unroll-for i 4
          (unroll-for j 4
            (call-stmt simdgroup_multiply_accumulate
                       (ref acc (+ (* i 4) j)) (ref ma i) (ref mb j) (ref acc (+ (* i 4) j))))))
      (tg-barrier))))

(def (%q2ta-64x64-epilogue-stmts)
  (gpu-dsl-stmts #f
    (if (and (<= (+ bm 64) (field p B)) (<= (+ bn 64) (field p N)))
      ((unroll-for i 4
         (unroll-for j 4
           (call-stmt simdgroup_store (ref acc (+ (* i 4) j))
                      (+ C (* (call ulong (+ (+ bm sg_m) (* i 8))) (call ulong (field p N)))
                         (call ulong (+ (+ bn sg_n) (* j 8))))
                      (field p N)))))
      ((for (decl uint half_m 0) (< half_m 2) (++ half_m)
         (when (== (shr sgid 1) half_m)
           (unroll-for i 4
             (unroll-for j 4
               (call-stmt simdgroup_store (ref acc (+ (* i 4) j))
                          (+ sOut (+ (* (* i 8) 64) (+ sg_n (* j 8)))) (int 64)))))
         (tg-barrier)
         (for (decl uint idx tid) (< idx (* 32 64)) (+= idx 128)
           (decl uint lm (shr idx 6)) (decl uint ln (bit-and idx 63))
           (decl uint gm (+ (+ bm (* half_m 32)) lm)) (decl uint gn (+ bn ln))
           (when (and (< gm (field p B)) (< gn (field p N)))
             (set! (ref C (+ (* (call ulong gm) (call ulong (field p N))) (call ulong gn)))
                   (ref sOut (+ (* lm 64) ln)))))
         (tg-barrier))))))

(def (stage-msl-q2t-amx-64x64-dirA (dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((loop-stmts (%q2ta-64x64-kloop-stmts))
        (epi-stmts  (%q2ta-64x64-epilogue-stmts)))
    (%q2ta-finalize "q2t_amx_64x64_dirA" "kont_ast_q2t_amx_64x64_dirA" dim
      '(((device const half*) A_f16 (buffer 0))
        ((device const uint2*) W_q2t (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q2tParams&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (tg-array half4 lut 256)
        (tg-array2 half sB 64 72)
        (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sB 0 0))))
        (for (decl uint i tid) (< i 256) (+= i 128)
          (set! (ref lut i) (call q2t_u8_to_h4 i)))
        (tg-barrier)
        (const-decl uint bm (* (field tgid y) 64)) (const-decl uint bn (* (field tgid x) 64))
        (const-decl uint sg_m (* (shr sgid 1) 32)) (const-decl uint sg_n (* (bit-and sgid 1) 32))
        (const-decl uint nb (field p nb))
        (const-decl uint n_u2 (* nb 4))
        (const-decl uint n_hblks (* nb 2))
        (decl (device const half*) scales (+ (cast (device const half*) W_q2t) (field p sc_off_h)))
        (array-decl simdgroup_float8x8 acc 16)
        (unroll-for i 4
          (unroll-for j 4
            (set! (ref acc (+ (* i 4) j)) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))))
        (const-decl uint lr (shr tid 1)) (const-decl uint wh (bit-and tid 1)) (const-decl uint gr (+ bn lr))
        (const-decl bool valid_r (< gr (field p N)))
        ,@loop-stmts
        ,@epi-stmts))))

;;; 6C/6D. Parametric FastCommodity 2.25 KB 1-Simdgroup Exact-Scale Q2T AMX (BK=64, 32t)
;;;        bm-tiles=1 -> 8x16 (`kont_msl_q2t_amx_8x16_bk64_1sg`)
;;;        bm-tiles=2 -> 16x16 (`kont_msl_q2t_amx_16x16_bk64_1sg`)
(def (%q2ta-1sg-kloop-stmts (bm-tiles : :fixnum))
  (gpu-dsl-stmts #f
    (for (decl uint hblk 0) (< hblk n_hblks) (++ hblk)
      (decl uint blk (shr hblk 1))
      (decl uint2 w (?: valid_r
                        (ref W_q2t (+ (* (call ulong gr) (call ulong n_u2)) (call ulong (+ (* hblk 2) w_half))))
                        (call uint2 #x55555555)))
      (decl half s (?: valid_r
                       (ref scales (+ (* (call ulong gr) (call ulong nb)) (call ulong blk)))
                       (call half (half 0.0))))
      (decl (threadgroup half4*) dst (cast (threadgroup half4*) (addr (ref2 sB lr (* w_half 32)))))
      (decl uint x (field w x))
      (set! (ref dst 0) (* (call q2t_u8_to_h4 x) s))          (set! (ref dst 1) (* (call q2t_u8_to_h4 (shr x 8)) s))
      (set! (ref dst 2) (* (call q2t_u8_to_h4 (shr x 16)) s)) (set! (ref dst 3) (* (call q2t_u8_to_h4 (shr x 24)) s))
      (set! x (field w y))
      (set! (ref dst 4) (* (call q2t_u8_to_h4 x) s))          (set! (ref dst 5) (* (call q2t_u8_to_h4 (shr x 8)) s))
      (set! (ref dst 6) (* (call q2t_u8_to_h4 (shr x 16)) s)) (set! (ref dst 7) (* (call q2t_u8_to_h4 (shr x 24)) s))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (const-decl uint k_base (* hblk 64))
      (pragma-unroll)
      (for (decl uint kk 0) (< kk 64) (+= kk 8)
        (decl simdgroup_half8x8 mb0) (decl simdgroup_half8x8 mb1)
        (call-stmt simdgroup_load mb0 (addr (ref2 sB 0 kk)) (int 72) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load mb1 (addr (ref2 sB 8 kk)) (int 72) (call ulong2 (int 0) (int 0)) true)
        (unroll-for mi ,bm-tiles
          (decl simdgroup_half8x8 ma)
          (call-stmt simdgroup_load ma
                     (+ A_f16 (* (call ulong (+ bm (* mi 8))) (call ulong (field p K))) (call ulong (+ k_base kk)))
                     (field p K))
          (call-stmt simdgroup_multiply_accumulate (ref acc (+ (* mi 2) 0)) ma mb0 (ref acc (+ (* mi 2) 0)))
          (call-stmt simdgroup_multiply_accumulate (ref acc (+ (* mi 2) 1)) ma mb1 (ref acc (+ (* mi 2) 1)))))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup))))

(def (stage-msl-q2t-amx-1sg (bm-tiles : :fixnum) (dim : :fixnum := 5120)) => staged-msl-kernel
  (let* ((bm-val (fx* bm-tiles 8))
         (op (string-append "q2t_amx_" (number->string bm-val) "x16_bk64_1sg"))
         (fn (string-append "kont_ast_" op))
         (loop-stmts (%q2ta-1sg-kloop-stmts bm-tiles)))
    (%q2ta-finalize op fn dim
      '(((device const half*) A_f16 (buffer 0))
        ((device const uint2*) W_q2t (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q2tParams&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (tg-array2 half sB 16 72)
        (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sB 0 0))))
        (const-decl uint bm (* (field tgid y) (u ,bm-val)))
        (const-decl uint bn (* (field tgid x) 16))
        (const-decl uint nb (field p nb))
        (const-decl uint n_u2 (* nb 4))
        (const-decl uint n_hblks (* nb 2))
        (decl (device const half*) scales (+ (cast (device const half*) W_q2t) (field p sc_off_h)))
        (array-decl simdgroup_float8x8 acc ,(fx* bm-tiles 2))
        (unroll-for mi ,bm-tiles
          (set! (ref acc (+ (* mi 2) 0)) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
          (set! (ref acc (+ (* mi 2) 1)) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
        (const-decl uint lr (shr tid 1)) (const-decl uint w_half (bit-and tid 1)) (const-decl uint gr (+ bn lr))
        (const-decl bool valid_r (< gr (field p N)))
        ,@loop-stmts
        (unroll-for mi ,bm-tiles
          (call-stmt simdgroup_store (ref acc (+ (* mi 2) 0)) (+ sOut (* (* mi 8) 16)) (int 16))
          (call-stmt simdgroup_store (ref acc (+ (* mi 2) 1)) (+ sOut (+ (* (* mi 8) 16) 8)) (int 16)))
        (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
        (for (decl uint idx tid) (< idx (u ,(fx* bm-val 16))) (+= idx 32)
          (decl uint lm (shr idx 4)) (decl uint ln (bit-and idx 15))
          (decl uint gm (+ bm lm))   (decl uint gn (+ bn ln))
          (when (and (< gm (field p B)) (< gn (field p N)))
            (set! (ref C (+ (* (call ulong gm) (call ulong (field p N))) (call ulong gn)))
                  (ref sOut (+ (* lm 16) ln)))))))))

;;; 6E. FastCommodity 11.0 KB Direct-A_f16 Fused Gate+Up+SwiGLU Q2T AMX 64x32 (BK=64, 4 SGs = 128t)
;;;     Contiguous `sB[64][72]` aliases `sBg = sB[0..31]`, `sBu = sB[32..63]` (9216 B)
;;;     and epilogue `sOutG = (float*)sB` (4096 B), `sOutU = sOutG + 1024` (4096 B).
(def (%q2ta-swiglu-64x32-kloop-stmts)
  (gpu-dsl-stmts #f
    (for (decl uint hblk 0) (< hblk n_hblks) (++ hblk)
      (decl uint blk (shr hblk 1))
      (decl ulong woff (+ (* (call ulong gr) (call ulong n_u)) (call ulong (+ (* hblk 4) q4))))
      (decl ulong soff (+ (* (call ulong gr) (call ulong nb))  (call ulong blk)))
      (decl uint wg (?: valid_r (ref Wg woff) #x55555555))
      (decl uint wu (?: valid_r (ref Wu woff) #x55555555))
      (decl half scg (?: valid_r (ref sg soff) (call half (half 0.0))))
      (decl half scu (?: valid_r (ref su soff) (call half (half 0.0))))
      (decl (threadgroup half4*) dg (cast (threadgroup half4*) (addr (ref2 sB lr ac))))
      (decl (threadgroup half4*) du (cast (threadgroup half4*) (addr (ref2 sB (+ 32 lr) ac))))
      (decl uchar4 bg (call-t as_type (uchar4) wg))
      (decl uchar4 bu (call-t as_type (uchar4) wu))
      (set! (ref dg 0) (* (ref lut (field bg x)) scg)) (set! (ref dg 1) (* (ref lut (field bg y)) scg))
      (set! (ref dg 2) (* (ref lut (field bg z)) scg)) (set! (ref dg 3) (* (ref lut (field bg w)) scg))
      (set! (ref du 0) (* (ref lut (field bu x)) scu)) (set! (ref du 1) (* (ref lut (field bu y)) scu))
      (set! (ref du 2) (* (ref lut (field bu z)) scu)) (set! (ref du 3) (* (ref lut (field bu w)) scu))
      (tg-barrier)
      (const-decl uint k_base (* hblk 64))
      (pragma-unroll)
      (for (decl uint kk 0) (< kk 64) (+= kk 8)
        (array-decl simdgroup_half8x8 ma 4)
        (decl simdgroup_half8x8 mbg0) (decl simdgroup_half8x8 mbg1)
        (decl simdgroup_half8x8 mbu0) (decl simdgroup_half8x8 mbu1)
        (unroll-for i 4
          (call-stmt simdgroup_load (ref ma i)
                     (+ A_f16 (* (call ulong (+ (+ bm sg_m) (* i 8))) (call ulong (field p K))) (call ulong (+ k_base kk)))
                     (field p K)))
        (call-stmt simdgroup_load mbg0 (addr (ref2 sB (+ sg_n 0) kk)) (int 72) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load mbg1 (addr (ref2 sB (+ sg_n 8) kk)) (int 72) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load mbu0 (addr (ref2 sB (+ 32 (+ sg_n 0)) kk)) (int 72) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load mbu1 (addr (ref2 sB (+ 32 (+ sg_n 8)) kk)) (int 72) (call ulong2 (int 0) (int 0)) true)
        (unroll-for i 4
          (call-stmt simdgroup_multiply_accumulate (ref ag (+ (* i 2) 0)) (ref ma i) mbg0 (ref ag (+ (* i 2) 0)))
          (call-stmt simdgroup_multiply_accumulate (ref ag (+ (* i 2) 1)) (ref ma i) mbg1 (ref ag (+ (* i 2) 1)))
          (call-stmt simdgroup_multiply_accumulate (ref au (+ (* i 2) 0)) (ref ma i) mbu0 (ref au (+ (* i 2) 0)))
          (call-stmt simdgroup_multiply_accumulate (ref au (+ (* i 2) 1)) (ref ma i) mbu1 (ref au (+ (* i 2) 1)))))
      (tg-barrier))))

(def (%q2ta-swiglu-64x32-epilogue-stmts)
  (gpu-dsl-stmts #f
    (for (decl uint half_m 0) (< half_m 2) (++ half_m)
      (when (== (shr sgid 1) half_m)
        (unroll-for i 4
          (unroll-for j 2
            (call-stmt simdgroup_store (ref ag (+ (* i 2) j)) (+ sOutG (+ (* (* i 8) 32) (+ sg_n (* j 8)))) (int 32))
            (call-stmt simdgroup_store (ref au (+ (* i 2) j)) (+ sOutU (+ (* (* i 8) 32) (+ sg_n (* j 8)))) (int 32)))))
      (tg-barrier)
      (for (decl uint idx tid) (< idx (* 32 32)) (+= idx 128)
        (decl uint lm (shr idx 5)) (decl uint ln (bit-and idx 31))
        (decl uint gm (+ (+ bm (* half_m 32)) lm)) (decl uint gn (+ bn ln))
        (when (and (< gm (field p B)) (< gn (field p N)))
          (decl float gv (ref sOutG (+ (* lm 32) ln)))
          (set! (ref C (+ (* (call ulong gm) (call ulong (field p N))) (call ulong gn)))
                (* (/ gv (+ 1.0 (expf (neg gv)))) (ref sOutU (+ (* lm 32) ln))))))
      (tg-barrier))))

(def (stage-msl-q2t-amx-fused-swiglu-64x32-dirA (dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((loop-stmts (%q2ta-swiglu-64x32-kloop-stmts))
        (epi-stmts  (%q2ta-swiglu-64x32-epilogue-stmts)))
    (%q2ta-finalize "q2t_amx_fused_swiglu_64x32_dirA" "kont_ast_q2t_amx_fused_swiglu_64x32_dirA" dim
      '(((device const half*) A_f16 (buffer 0))
        ((device const uint*) Wg (buffer 1))
        ((device const uint*) Wu (buffer 2))
        ((device float*) C (buffer 3))
        ((constant Q2tParams&) p (buffer 4))
        (uint3 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (tg-array half4 lut 256)
        (tg-array2 half sB 64 72)
        (decl (threadgroup float*) sOutG (cast (threadgroup float*) (addr (ref2 sB 0 0))))
        (decl (threadgroup float*) sOutU (+ sOutG 1024))
        (for (decl uint i tid) (< i 256) (+= i 128)
          (set! (ref lut i) (call q2t_u8_to_h4 i)))
        (tg-barrier)
        (const-decl uint bm (* (field tgid y) 64)) (const-decl uint bn (* (field tgid x) 32))
        (const-decl uint sg_m (* (shr sgid 1) 32)) (const-decl uint sg_n (* (bit-and sgid 1) 16))
        (const-decl uint nb (field p nb))
        (const-decl uint n_u (* nb 8))
        (const-decl uint n_hblks (* nb 2))
        (decl (device const half*) sg (+ (cast (device const half*) Wg) (field p sc_off_h)))
        (decl (device const half*) su (+ (cast (device const half*) Wu) (field p sc_off_h)))
        (array-decl simdgroup_float8x8 ag 8)
        (array-decl simdgroup_float8x8 au 8)
        (unroll-for i 4
          (unroll-for j 2
            (set! (ref ag (+ (* i 2) j)) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
            (set! (ref au (+ (* i 2) j)) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))))
        (const-decl uint lr (shr tid 2)) (const-decl uint q4 (bit-and tid 3)) (const-decl uint gr (+ bn lr))
        (const-decl bool valid_r (< gr (field p N)))
        (const-decl uint ac (* q4 16))
        ,@loop-stmts
        ,@epi-stmts))))
