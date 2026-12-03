;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-AST 27B Main-Battlefield Hybrid-SSM & Q2T Ternary MSL Staging Compiler
;;; (`kernel/tile-pipeline/ssm-ast.ss`, ADR-0057 Stage VII).
;;;
;;; Synthesizes 27B-specialized Apple Silicon Metal kernels directly from 100%
;;; pure structural Scheme S-expression ASTs (zero `(raw ...)`, zero C syntax
;;; string literals, zero `string-append` C fragments), rendered solely via
;;; `:tao3k/kontinuum/compiler/abi/c-ast` (`render-msl-ast`) and statically
;;; verified by `msl-sexpr-audit-0ulp-clean?` + 32 KiB TG SRAM bounds:
;;;   1. `stage-msl-ssm-f32-ab-bm-0ulp`: parametric BM in {1,4,8} 0-ULP
;;;      batch-invariant F32 `w_a + w_b` projection (compile-time unrolled BM
;;;      accumulators, 8x less weight DRAM, literal `memcmp == 0` with B=1).
;;;   2. `stage-msl-ssm-f32-ab-amx32`: 32x32 FP32 AMX `w_a + w_b` projection
;;;      (stride-36 bank-conflict-free `sA[32][36]` + `sW[32][36]` = 9.0 KiB).
;;;   3. `stage-msl-ssm-conv1d-d4-par-0ulp`: parallel 0-ULP `d_conv=4` float4
;;;      causal Conv1d + SiLU (READ-ONLY on slab, 100% race-free).
;;;   4. `stage-msl-q2t-amx-27b`: 27B Split-SoA 2-bit ternary `Q2T` `0x6400`
;;;      FP16 magic unpack (`q2t_u8_to_h4(x) * s`, statically free of FP16
;;;      catastrophic cancellation) into `simdgroup_float8x8` AMX tiles.
;;;
;;; Strictly zero `:clan/poo/*` imports so this module compiles directly into
;;; AOT True-SMP `kontinuum-serve`.

(import "./msl-staging.ss"
        "./tile-algebra.ss")

(export stage-msl-ssm-f32-ab-bm-0ulp
        stage-msl-ssm-f32-ab-amx32
        stage-msl-ssm-conv1d-d4-par-0ulp
        stage-msl-q2t-amx-27b
        stage-msl-flash-gqa-s8-merge-d256
        stage-msl-gqa-split-qg-d256
        stage-msl-gqa-sigmoid-gate-f4
        stage-msl-cascade-super32-pack-q-d256
        stage-msl-27b-ssm-suite)

(def (%sym prefix n)
  (string->symbol (string-append prefix (number->string n))))

(def (%iota-n n)
  (let lp ((i (fx- n 1)) (acc '()))
    (if (fx< i 0) acc (lp (fx- i 1) (cons i acc)))))

;;; =========================================================================
;;; 1. Pure-AST Parametric BM-Tiled 0-ULP `ssm_f32_ab_bm_0ulp` (BM in {1,4,8})
;;; =========================================================================

(def (stage-msl-ssm-f32-ab-bm-0ulp (bm : :fixnum := 8)
                                   (n-h : :fixnum := 48)
                                   (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-msl-ssm-f32-ab-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> n-h 0) (fx> k-dim 0) (fx= (fxmodulo k-dim 4) 0))
    (error "stage-msl-ssm-f32-ab-bm-0ulp requires K multiple of 4" n-h k-dim))
  (let* ((rs       (%iota-n bm))
         (sram-b   (fx* bm 16)) ;; threadgroup float sh[bm][4]
         (fn-name  (string-append "kont_ast_ssm_f32_ab_bm" (number->string bm)
                                  "_h" (number->string n-h) "_k" (number->string k-dim)))
         (a-decls  (map (lambda (r)
                          `(decl (device const float4*) ,(%sym "a" r)
                             (+ A (* (call ulong (+ b0 ,r)) (call ulong (field p K4))))))
                        rs))
         (fma-full (map (lambda (r)
                          `(set! (ref acc ,r) (call fma (ref ,(%sym "a" r) i) wv (ref acc ,r))))
                        rs))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct SsmAbKparParams
                (uint B) (uint n_h) (uint K4) (uint _pad))
              (kernel ,fn-name
                (((device const float4*) A (buffer 0))
                 ((device const float4*) Wa (buffer 1))
                 ((device const float4*) Wb (buffer 2))
                 ((device float*) Ca (buffer 3))
                 ((device float*) Cb (buffer 4))
                 ((constant SsmAbKparParams&) p (buffer 5))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup)
                 (uint sg simdgroup_index_in_threadgroup)
                 (uint lane thread_index_in_simdgroup))
                (decl uint b0 (* (field tgid y) ,bm))
                (decl uint g (field tgid x))
                (if (or (>= b0 (field p B)) (>= g (* 2 (field p n_h)))) ((return)))
                (decl uint is_b (?: (>= g (field p n_h)) 1 0))
                (decl uint row (?: (!= is_b 0) (- g (field p n_h)) g))
                (decl uint nb_r (call min ,bm (- (field p B) b0)))
                (decl (device const float4*) wrow
                  (+ (?: (!= is_b 0) Wb Wa) (* (call ulong row) (call ulong (field p K4)))))
                (array-decl float4 acc ,bm)
                (unroll-for r ,bm
                  (set! (ref acc r) (call float4 0.0)))
                (if (== nb_r ,bm)
                  (,@a-decls
                   (for (decl uint i tid) (< i (field p K4)) (+= i 128)
                     (decl float4 wv (ref wrow i))
                     ,@fma-full))
                  ((for (decl uint i tid) (< i (field p K4)) (+= i 128)
                     (decl float4 wv (ref wrow i))
                     (for (decl uint r 0) (< r nb_r) (++ r)
                       (set! (ref acc r)
                             (call fma (ref A (+ (* (call ulong (+ b0 r)) (call ulong (field p K4))) i))
                                   wv (ref acc r)))))))
                (tg-array2 float sh ,bm 4)
                (for (decl uint r 0) (< r nb_r) (++ r)
                  (decl float s (call simd_sum (+ (+ (field (ref acc r) x) (field (ref acc r) y))
                                                  (+ (field (ref acc r) z) (field (ref acc r) w)))))
                  (if (== lane 0) ((set! (ref2 sh r sg) s))))
                (tg-barrier)
                (if (< tid nb_r)
                  ((decl float tot (+ (+ (ref2 sh tid 0) (ref2 sh tid 1))
                                      (+ (ref2 sh tid 2) (ref2 sh tid 3))))
                   (decl ulong out_idx (+ (* (call ulong (+ b0 tid)) (call ulong (field p n_h)))
                                          (call ulong row)))
                   (if (!= is_b 0)
                     ((set! (ref Cb out_idx) tot))
                     ((set! (ref Ca out_idx) tot)))))))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "stage-msl-ssm-f32-ab-bm-0ulp failed Audit0ULP AST lint" fn-name))
    (finalize-staged-kernel "ssm_f32_ab_bm_0ulp" fn-name k-dim sram-b ir #t)))

;;; =========================================================================
;;; 2. Pure-AST 32x32 FP32 AMX `ssm_f32_ab_amx32` (Bank-Conflict-Free Stride 36)
;;; =========================================================================

(def (stage-msl-ssm-f32-ab-amx32 (n-h : :fixnum := 48) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((stride  36)
         (sram-b  (fx* 2 (fx* 32 (fx* stride 4)))) ;; sA[32][36] + sW[32][36] = 9,216 B
         (fn-name (string-append "kont_ast_ssm_f32_ab_amx32_h" (number->string n-h)
                                 "_k" (number->string k-dim)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (include <metal_simdgroup_matrix>)
              (using metal)
              (struct SsmAbKparParams
                (uint B) (uint n_h) (uint K4) (uint _pad))
              (kernel ,fn-name
                (((device const float*) A (buffer 0))
                 ((device const float*) Wa (buffer 1))
                 ((device const float*) Wb (buffer 2))
                 ((device float*) Ca (buffer 3))
                 ((device float*) Cb (buffer 4))
                 ((constant SsmAbKparParams&) p (buffer 5))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup)
                 (uint sg simdgroup_index_in_threadgroup))
                (const-decl uint b0 (* (field tgid y) 32))
                (const-decl uint g0 (* (field tgid x) 32))
                (const-decl uint K (* (field p K4) 4))
                (const-decl uint G2 (* (field p n_h) 2))
                (if (or (>= b0 (field p B)) (>= g0 G2)) ((return)))
                (tg-array2 float sA 32 ,stride)
                (tg-array2 float sW 32 ,stride)
                (decl simdgroup_float8x8 c00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 c01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 c10 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 c11 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (const-decl uint sg_r (* (shr sg 1) 16))
                (const-decl uint sg_c (* (bit-and sg 1) 16))
                (const-decl uint ld_r (shr tid 2))
                (const-decl uint ld_c (* (bit-and tid 3) 8))
                (const-decl uint bg (+ b0 ld_r))
                (const-decl uint gg (+ g0 ld_r))
                (const-decl bool valid_a (< bg (field p B)))
                (const-decl bool valid_w (< gg G2))
                (const-decl uint is_b (?: (>= gg (field p n_h)) 1 0))
                (const-decl uint wrow_idx (?: (!= is_b 0) (- gg (field p n_h)) gg))
                (decl (device const float*) a_ptr (?: valid_a (+ A (* (call ulong bg) (call ulong K))) A))
                (decl (device const float*) w_ptr (?: valid_w (+ (?: (!= is_b 0) Wb Wa) (* (call ulong wrow_idx) (call ulong K))) Wa))
                (for (decl uint k0 0) (< k0 K) (+= k0 32)
                  (if (and valid_a (< (+ k0 ld_c 7) K))
                    ((set! (deref-cast (threadgroup float4*) (addr (ref2 sA ld_r (+ ld_c 0))))
                           (deref-cast (device const float4*) (+ a_ptr k0 ld_c 0)))
                     (set! (deref-cast (threadgroup float4*) (addr (ref2 sA ld_r (+ ld_c 4))))
                           (deref-cast (device const float4*) (+ a_ptr k0 ld_c 4))))
                    ((unroll-for x 8
                       (set! (ref2 sA ld_r (+ ld_c x))
                             (?: (and valid_a (< (+ k0 ld_c x) K)) (ref a_ptr (+ k0 ld_c x)) 0.0)))))
                  (if (and valid_w (< (+ k0 ld_c 7) K))
                    ((set! (deref-cast (threadgroup float4*) (addr (ref2 sW ld_r (+ ld_c 0))))
                           (deref-cast (device const float4*) (+ w_ptr k0 ld_c 0)))
                     (set! (deref-cast (threadgroup float4*) (addr (ref2 sW ld_r (+ ld_c 4))))
                           (deref-cast (device const float4*) (+ w_ptr k0 ld_c 4))))
                    ((unroll-for x 8
                       (set! (ref2 sW ld_r (+ ld_c x))
                             (?: (and valid_w (< (+ k0 ld_c x) K)) (ref w_ptr (+ k0 ld_c x)) 0.0)))))
                  (tg-barrier)
                  (for (decl uint ks 0) (< ks 32) (+= ks 8)
                    (decl simdgroup_float8x8 am0)
                    (decl simdgroup_float8x8 am1)
                    (decl simdgroup_float8x8 wm0)
                    (decl simdgroup_float8x8 wm1)
                    (call-stmt simdgroup_load am0 (addr (ref2 sA (+ sg_r 0) ks)) (int ,stride))
                    (call-stmt simdgroup_load am1 (addr (ref2 sA (+ sg_r 8) ks)) (int ,stride))
                    (call-stmt simdgroup_load wm0 (addr (ref2 sW (+ sg_c 0) ks)) (int ,stride) (call ulong2 (int 0) (int 0)) true)
                    (call-stmt simdgroup_load wm1 (addr (ref2 sW (+ sg_c 8) ks)) (int ,stride) (call ulong2 (int 0) (int 0)) true)
                    (call-stmt simdgroup_multiply_accumulate c00 am0 wm0 c00)
                    (call-stmt simdgroup_multiply_accumulate c01 am0 wm1 c01)
                    (call-stmt simdgroup_multiply_accumulate c10 am1 wm0 c10)
                    (call-stmt simdgroup_multiply_accumulate c11 am1 wm1 c11))
                  (tg-barrier))
                (call-stmt simdgroup_store c00 (addr (ref2 sA (+ sg_r 0) (+ sg_c 0))) (int ,stride))
                (call-stmt simdgroup_store c01 (addr (ref2 sA (+ sg_r 0) (+ sg_c 8))) (int ,stride))
                (call-stmt simdgroup_store c10 (addr (ref2 sA (+ sg_r 8) (+ sg_c 0))) (int ,stride))
                (call-stmt simdgroup_store c11 (addr (ref2 sA (+ sg_r 8) (+ sg_c 8))) (int ,stride))
                (tg-barrier)
                (unroll-for x 8
                  (decl uint gc (+ g0 ld_c x))
                  (if (and valid_a (< gc G2))
                    ((decl uint ob (?: (>= gc (field p n_h)) 1 0))
                     (decl uint orow (?: (!= ob 0) (- gc (field p n_h)) gc))
                     (decl ulong oidx (+ (* (call ulong bg) (call ulong (field p n_h))) (call ulong orow)))
                     (if (!= ob 0)
                       ((set! (ref Cb oidx) (ref2 sA ld_r (+ ld_c x))))
                       ((set! (ref Ca oidx) (ref2 sA ld_r (+ ld_c x))))))))))))
    (unless (and (fx<= sram-b +apple-max-tg-sram-bytes+) (msl-sexpr-audit-0ulp-clean? ir))
      (error "stage-msl-ssm-f32-ab-amx32 failed static verification" fn-name sram-b))
    (finalize-staged-kernel "ssm_f32_ab_amx32" fn-name k-dim sram-b ir #f)))

;;; =========================================================================
;;; 3. Pure-AST Parallel 0-ULP `ssm_conv1d_d4_par_0ulp` (Float4, Race-Free)
;;; =========================================================================

(def (stage-msl-ssm-conv1d-d4-par-0ulp (d-qkv : :fixnum := 10240))
  => staged-msl-kernel
  (unless (and (fx> d-qkv 0) (fx= (fxmodulo d-qkv 4) 0))
    (error "stage-msl-ssm-conv1d-d4-par-0ulp requires D_qkv multiple of 4" d-qkv))
  (let* ((fn-name (string-append "kont_ast_ssm_conv1d_d4_par_qkv" (number->string d-qkv)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct SsmLayerParams
                (uint B) (uint n_chains) (uint n_heads) (uint d_k) (uint d_v) (uint d_conv)
                (uint D_k) (uint D_v) (uint D_qkv) (uint tokens_per_block) (uint max_blocks_per_seq)
                (uint block_stride_f32) (uint conv_elems) (uint state_elems) (float rms_eps)
                (uint ring_capture) (uint ring_row_stride_f32) (uint n_k_heads)
                (uint q_scale_inv_sqrt) (uint has_a_scale) (uint state_mode) (uint decoupled_ssm))
              (inline-fn float ssm_silu ((float x))
                (return (/ x (+ 1.0 (call exp (neg x))))))
              (inline-fn int ssm_resolve_src_bid (((device const int*) pt) ((device const int*) ss)
                                                  (uint b) (uint pos) ((constant SsmLayerParams&) p))
                (if (!= (field p decoupled_ssm) 0) ((return (ref ss b))))
                (decl uint sb (?: (== (% pos (field p tokens_per_block)) 0)
                                  (- (/ pos (field p tokens_per_block)) 1)
                                  (/ pos (field p tokens_per_block))))
                (return (ref pt (+ (* b (field p max_blocks_per_seq)) sb))))
              (kernel ,fn-name
                (((device const float*) qkv_in (buffer 0))
                 ((device const float*) conv_w (buffer 1))
                 ((device float*) qkv_act (buffer 2))
                 ((device const float*) slab_layer_f32 (buffer 3))
                 ((device const int*) page_table (buffer 4))
                 ((device const uint*) positions (buffer 5))
                 ((device const uint*) chain_offsets (buffer 6))
                 ((device const uint*) chain_rows (buffer 7))
                 ((constant SsmLayerParams&) p (buffer 8))
                 ((device const int*) ssm_slots (buffer 9))
                 (uint3 tgid threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup))
                (decl uint c4 (* (+ (* (field tgid x) 64) tid) 4))
                (decl uint t (field tgid y))
                (decl uint g (field tgid z))
                (if (or (>= c4 (field p D_qkv)) (>= g (field p n_chains))) ((return)))
                (decl uint c_start (ref chain_offsets g))
                (decl uint c_end (ref chain_offsets (+ g 1)))
                (if (>= t (- c_end c_start)) ((return)))
                (decl uint idx (+ c_start t))
                (decl uint b (ref chain_rows idx))
                (decl float4 cw0 (deref-cast (device const float4*) (+ conv_w (* (call ulong (+ c4 0)) (ul 4)))))
                (decl float4 cw1 (deref-cast (device const float4*) (+ conv_w (* (call ulong (+ c4 1)) (ul 4)))))
                (decl float4 cw2 (deref-cast (device const float4*) (+ conv_w (* (call ulong (+ c4 2)) (ul 4)))))
                (decl float4 cw3 (deref-cast (device const float4*) (+ conv_w (* (call ulong (+ c4 3)) (ul 4)))))
                (decl float4 w0 (call float4 (field cw0 x) (field cw1 x) (field cw2 x) (field cw3 x)))
                (decl float4 w1 (call float4 (field cw0 y) (field cw1 y) (field cw2 y) (field cw3 y)))
                (decl float4 w2 (call float4 (field cw0 z) (field cw1 z) (field cw2 z) (field cw3 z)))
                (decl float4 w3 (call float4 (field cw0 w) (field cw1 w) (field cw2 w) (field cw3 w)))
                (decl float4 r0 (call float4 0.0))
                (decl float4 r1 (call float4 0.0))
                (decl float4 r2 (call float4 0.0))
                (if (< t 3)
                  ((decl uint b0 (ref chain_rows c_start))
                   (decl uint pos0 (ref positions b0))
                   (decl float4 h0 (call float4 0.0))
                   (decl float4 h1 (call float4 0.0))
                   (decl float4 h2 (call float4 0.0))
                   (if (> pos0 0)
                     ((decl int src_bid (call ssm_resolve_src_bid page_table ssm_slots b0 pos0 p))
                      (decl (device const float*) src
                        (+ slab_layer_f32 (* (call ulong src_bid) (call ulong (field p block_stride_f32)))
                           (* (call ulong c4) (ul 3))))
                      (set! h0 (call float4 (ref src 0) (ref src 3) (ref src 6) (ref src 9)))
                      (set! h1 (call float4 (ref src 1) (ref src 4) (ref src 7) (ref src 10)))
                      (set! h2 (call float4 (ref src 2) (ref src 5) (ref src 8) (ref src 11)))))
                   (if (== t 0)
                     ((set! r0 h0) (set! r1 h1) (set! r2 h2))
                     ((if (== t 1)
                        ((set! r0 h1)
                         (set! r1 h2)
                         (set! r2 (deref-cast (device const float4*)
                                    (+ qkv_in (* (call ulong (ref chain_rows c_start)) (call ulong (field p D_qkv)))
                                       (call ulong c4)))))
                        ((set! r0 h2)
                         (set! r1 (deref-cast (device const float4*)
                                    (+ qkv_in (* (call ulong (ref chain_rows c_start)) (call ulong (field p D_qkv)))
                                       (call ulong c4))))
                         (set! r2 (deref-cast (device const float4*)
                                    (+ qkv_in (* (call ulong (ref chain_rows (+ c_start 1))) (call ulong (field p D_qkv)))
                                       (call ulong c4)))))))))
                  ((set! r0 (deref-cast (device const float4*)
                              (+ qkv_in (* (call ulong (ref chain_rows (- idx 3))) (call ulong (field p D_qkv))) (call ulong c4))))
                   (set! r1 (deref-cast (device const float4*)
                              (+ qkv_in (* (call ulong (ref chain_rows (- idx 2))) (call ulong (field p D_qkv))) (call ulong c4))))
                   (set! r2 (deref-cast (device const float4*)
                              (+ qkv_in (* (call ulong (ref chain_rows (- idx 1))) (call ulong (field p D_qkv))) (call ulong c4))))))
                (decl float4 x_cur (deref-cast (device const float4*)
                                     (+ qkv_in (* (call ulong b) (call ulong (field p D_qkv))) (call ulong c4))))
                (decl float4 acc (* r0 w0))
                (set! acc (+ acc (* r1 w1)))
                (set! acc (+ acc (* r2 w2)))
                (set! acc (+ acc (* x_cur w3)))
                (set! (deref-cast (device float4*)
                        (+ qkv_act (* (call ulong b) (call ulong (field p D_qkv))) (call ulong c4)))
                      (call float4 (call ssm_silu (field acc x)) (call ssm_silu (field acc y))
                            (call ssm_silu (field acc z)) (call ssm_silu (field acc w))))))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "stage-msl-ssm-conv1d-d4-par-0ulp failed Audit0ULP AST lint" fn-name))
    (finalize-staged-kernel "ssm_conv1d_d4_par_0ulp" fn-name d-qkv 0 ir #t)))

;;; =========================================================================
;;; 4. Pure-AST 27B Split-SoA 2-Bit Ternary `Q2T` Exact Unpack AMX Tile
;;;    (Zero FP16 catastrophic cancellation: exact `q2t_u8_to_h4(b) * s`!)
;;; =========================================================================

(def (stage-msl-q2t-amx-27b (tile-m : :fixnum := 16) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (memv tile-m '(8 16))
    (error "stage-msl-q2t-amx-27b requires tile-m in {8, 16}" tile-m))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-msl-q2t-amx-27b requires K multiple of 128" k-dim))
  (let* ((bm-tiles (quotient tile-m 8))
         (stride   72)
         (sram-b   (fx* 16 (fx* stride 2))) ;; sB[16][72] half = 2,304 B
         (fn-name  (string-append "kont_ast_q2t_amx_" (number->string tile-m) "x16_k" (number->string k-dim)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (include <metal_simdgroup_matrix>)
              (using metal)
              (struct Q2tParams
                (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
              ;; Exact IEEE-754 0x6400 ternary unpack: q in {0,1,2} -> {-1,0,+1} as half4,
              ;; multiplied by scale `s` AFTER subtracting 1025.0h (ADR-0056: 1,443x lower error!).
              (inline-fn half4 q2t_u8_to_h4 ((uint b))
                (decl ushort4 u (call ushort4 (bit-and b 3) (bit-and (shr b 2) 3)
                                      (bit-and (shr b 4) 3) (bit-and (shr b 6) 3)))
                (return (- (call-t as_type (half4) (bit-or u (call ushort4 25600)))
                           (call half4 (half 1025.0)))))
              (kernel ,fn-name
                (((device const half*) A_f16 (buffer 0))
                 ((device const uint*) Q2t (buffer 1))
                 ((device float*) C (buffer 2))
                 ((constant Q2tParams&) p (buffer 3))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint lane thread_index_in_simdgroup))
                (const-decl uint n0 (* (field tgid x) 16))
                (const-decl uint b0 (* (field tgid y) ,tile-m))
                (if (or (>= n0 (field p N)) (>= b0 (field p B))) ((return)))
                (tg-array2 half sB 16 ,stride)
                (decl (device const half*) sc_base (+ (cast (device const half*) Q2t) (field p sc_off_h)))
                (decl simdgroup_float8x8 acc00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 acc01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                ,@(if (fx= bm-tiles 2)
                    '((decl simdgroup_float8x8 acc10 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                      (decl simdgroup_float8x8 acc11 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
                    '())
                (const-decl uint r (shr lane 1))
                (const-decl uint half_k (bit-and lane 1))
                (const-decl uint ng (+ n0 r))
                (const-decl bool valid_n (< ng (field p N)))
                (const-decl ulong r_wbase (* (call ulong ng) (call ulong (field p nb)) (ul 8)))
                (const-decl ulong r_sbase (* (call ulong ng) (call ulong (field p nb))))
                (for (decl uint blk 0) (< blk (field p nb)) (++ blk)
                  (decl half s (?: valid_n (ref sc_base (+ r_sbase (call ulong blk))) (half 0.0)))
                  (for (decl uint h64 0) (< h64 2) (++ h64)
                    (decl uint w0 (?: valid_n (ref Q2t (+ r_wbase (call ulong (+ (* blk 8) (* h64 4) (* half_k 2) 0)))) 0))
                    (decl uint w1 (?: valid_n (ref Q2t (+ r_wbase (call ulong (+ (* blk 8) (* h64 4) (* half_k 2) 1)))) 0))
                    (decl uint col (* half_k 32))
                    (set! (deref-cast (threadgroup half4*) (addr (ref2 sB r (+ col 0))))  (* (call q2t_u8_to_h4 (bit-and w0 255)) s))
                    (set! (deref-cast (threadgroup half4*) (addr (ref2 sB r (+ col 4))))  (* (call q2t_u8_to_h4 (bit-and (shr w0 8) 255)) s))
                    (set! (deref-cast (threadgroup half4*) (addr (ref2 sB r (+ col 8))))  (* (call q2t_u8_to_h4 (bit-and (shr w0 16) 255)) s))
                    (set! (deref-cast (threadgroup half4*) (addr (ref2 sB r (+ col 12)))) (* (call q2t_u8_to_h4 (shr w0 24)) s))
                    (set! (deref-cast (threadgroup half4*) (addr (ref2 sB r (+ col 16)))) (* (call q2t_u8_to_h4 (bit-and w1 255)) s))
                    (set! (deref-cast (threadgroup half4*) (addr (ref2 sB r (+ col 20)))) (* (call q2t_u8_to_h4 (bit-and (shr w1 8) 255)) s))
                    (set! (deref-cast (threadgroup half4*) (addr (ref2 sB r (+ col 24)))) (* (call q2t_u8_to_h4 (bit-and (shr w1 16) 255)) s))
                    (set! (deref-cast (threadgroup half4*) (addr (ref2 sB r (+ col 28)))) (* (call q2t_u8_to_h4 (shr w1 24)) s))
                    (tg-barrier)
                    (decl ulong k_off (+ (* (call ulong blk) (ul 128)) (* (call ulong h64) (ul 64))))
                    (for (decl uint ks 0) (< ks 64) (+= ks 8)
                      (decl simdgroup_half8x8 a0)
                      (decl simdgroup_half8x8 b0m)
                      (decl simdgroup_half8x8 b1m)
                      (call-stmt simdgroup_load a0 (+ A_f16 (* (call ulong b0) (call ulong (field p K))) k_off (call ulong ks)) (call ulong (field p K)))
                      (call-stmt simdgroup_load b0m (addr (ref2 sB 0 ks)) (int ,stride) (call ulong2 (int 0) (int 0)) true)
                      (call-stmt simdgroup_load b1m (addr (ref2 sB 8 ks)) (int ,stride) (call ulong2 (int 0) (int 0)) true)
                      (call-stmt simdgroup_multiply_accumulate acc00 a0 b0m acc00)
                      (call-stmt simdgroup_multiply_accumulate acc01 a0 b1m acc01)
                      ,@(if (fx= bm-tiles 2)
                          '((decl simdgroup_half8x8 a1)
                            (call-stmt simdgroup_load a1 (+ A_f16 (* (call ulong (+ b0 8)) (call ulong (field p K))) k_off (call ulong ks)) (call ulong (field p K)))
                            (call-stmt simdgroup_multiply_accumulate acc10 a1 b0m acc10)
                            (call-stmt simdgroup_multiply_accumulate acc11 a1 b1m acc11))
                          '()))
                    (tg-barrier)))
                (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sB 0 0))))
                (call-stmt simdgroup_store acc00 (+ sOut 0) (int 16))
                (call-stmt simdgroup_store acc01 (+ sOut 8) (int 16))
                ,@(if (fx= bm-tiles 2)
                    '((call-stmt simdgroup_store acc10 (+ sOut 128) (int 16))
                      (call-stmt simdgroup_store acc11 (+ sOut 136) (int 16)))
                    '())
                (tg-barrier)
                (for (decl uint idx lane) (< idx ,(* tile-m 16)) (+= idx 32)
                  (decl uint rb (shr idx 4))
                  (decl uint cn (bit-and idx 15))
                  (if (and (< (+ b0 rb) (field p B)) (< (+ n0 cn) (field p N)))
                    ((set! (ref C (+ (* (call ulong (+ b0 rb)) (call ulong (field p N))) (call ulong (+ n0 cn))))
                           (ref sOut idx)))))))))
    (unless (and (fx<= sram-b +apple-max-tg-sram-bytes+) (msl-sexpr-audit-0ulp-clean? ir))
      (error "stage-msl-q2t-amx-27b failed static verification" fn-name sram-b))
    (finalize-staged-kernel "q2t_amx_27b" fn-name k-dim sram-b ir #f)))

;;; =========================================================================
;;; 5. Pure-AST 27B Output-Gated GQA `head_dim=256` Kernels (ADR-0058)
;;; =========================================================================

(def (stage-msl-flash-gqa-s8-merge-d256 (head-dim : :fixnum := 256))
  => staged-msl-kernel
  (unless (memv head-dim '(64 128 256))
    (error "stage-msl-flash-gqa-s8-merge-d256 requires head-dim in {64, 128, 256}" head-dim))
  (let* ((fn-name (string-append "kont_ast_flash_gqa_s8_merge_d" (number->string head-dim)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct RopeScatterParams
                (uint B) (uint H) (uint KV) (uint n_heads) (uint n_kv_heads) (uint head_dim)
                (uint layer) (uint tokens_per_block) (uint block_stride_elems) (uint max_blocks_per_seq)
                (uint has_bias) (uint rope_neox) (float rope_theta) (uint rope_dim))
              (kernel ,fn-name
                (((device const float*) split_O (buffer 0))
                 ((device const float2*) split_MS (buffer 1))
                 ((device float*) OUT (buffer 2))
                 ((constant RopeScatterParams&) p (buffer 3))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint lane thread_index_in_simdgroup))
                (decl uint h (field tgid x))
                (decl uint b (field tgid y))
                (if (or (>= b (field p B)) (>= h (field p n_heads))) ((return)))
                (decl float g_max (neg FLT_MAX))
                (array-decl float2 ms 8)
                (unroll-for s 8
                  (set! (ref ms s) (ref split_MS (+ (* (+ (* (call ulong b) (ul 8)) (call ulong s))
                                                       (call ulong (field p n_heads))) (call ulong h))))
                  (if (and (> (field (ref ms s) y) 0.0) (> (field (ref ms s) x) g_max))
                    ((set! g_max (field (ref ms s) x)))))
                (decl float g_sum 0.0)
                (array-decl float scs 8)
                (unroll-for s 8
                  (set! (ref scs s) (?: (> (field (ref ms s) y) 0.0)
                                        (call exp2 (- (field (ref ms s) x) g_max)) 0.0))
                  (+= g_sum (* (field (ref ms s) y) (ref scs s))))
                (for (decl uint d0 (shl lane 2)) (< d0 ,head-dim) (+= d0 128)
                  (decl float4 g_out (call float4 0.0))
                  (unroll-for s 8
                    (if (> (field (ref ms s) y) 0.0)
                      ((decl ulong off (+ (* (+ (* (call ulong b) (ul 8)) (call ulong s))
                                             (call ulong (field p H)))
                                          (* (call ulong h) (ul ,head-dim)) (call ulong d0)))
                       (set! g_out (+ g_out (* (deref-cast (device const float4*) (+ split_O off))
                                               (ref scs s)))))))
                  (set! (deref-cast (device float4*)
                          (+ OUT (* (call ulong b) (call ulong (field p H)))
                             (* (call ulong h) (ul ,head-dim)) (call ulong d0)))
                        (/ g_out g_sum)))))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "stage-msl-flash-gqa-s8-merge-d256 failed Audit0ULP AST lint" fn-name))
    (finalize-staged-kernel "flash_gqa_s8_merge_d256" fn-name head-dim 0 ir #t)))

(def (stage-msl-gqa-split-qg-d256 (n-heads : :fixnum := 24) (head-dim : :fixnum := 256))
  => staged-msl-kernel
  (unless (and (fx= head-dim 256) (fx> n-heads 0))
    (error "stage-msl-gqa-split-qg-d256 requires head-dim=256" n-heads head-dim))
  (let* ((q-dim   (fx* n-heads head-dim))
         (fn-name (string-append "kont_ast_gqa_split_qg_h" (number->string n-heads) "_d256"))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct SplitQgParams (uint B) (uint n_heads) (uint head_dim) (uint _pad))
              (kernel ,fn-name
                (((device const float4*) qg_in (buffer 0))
                 ((device float4*) q_out (buffer 1))
                 ((device float4*) g_out (buffer 2))
                 ((constant SplitQgParams&) p (buffer 3))
                 (uint2 gid thread_position_in_grid))
                ;; Zero-division bitmask indexing for head_dim=256 (64 float4s/head).
                (decl uint idx4 (field gid x))
                (decl uint b (field gid y))
                (const-decl uint q4 (* (field p n_heads) 64))
                (if (or (>= b (field p B)) (>= idx4 q4)) ((return)))
                (decl uint h (shr idx4 6))
                (decl uint d4 (bit-and idx4 63))
                (decl ulong src_base (+ (* (call ulong b) (call ulong (* q4 2)))
                                        (* (call ulong h) (ul 128)) (call ulong d4)))
                (decl ulong dst_idx (+ (* (call ulong b) (call ulong q4)) (call ulong idx4)))
                (set! (ref q_out dst_idx) (ref qg_in src_base))
                (set! (ref g_out dst_idx) (ref qg_in (+ src_base (ul 64))))))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "stage-msl-gqa-split-qg-d256 failed Audit0ULP AST lint" fn-name))
    (finalize-staged-kernel "gqa_split_qg_d256" fn-name q-dim 0 ir #t)))

(def (stage-msl-gqa-sigmoid-gate-f4 (q-dim : :fixnum := 6144))
  => staged-msl-kernel
  (unless (and (fx> q-dim 0) (fx= (fxmodulo q-dim 4) 0))
    (error "stage-msl-gqa-sigmoid-gate-f4 requires q-dim multiple of 4" q-dim))
  (let* ((fn-name (string-append "kont_ast_gqa_sigmoid_gate_f4_q" (number->string q-dim)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (kernel ,fn-name
                (((device float4*) out_buf (buffer 0))
                 ((device const float4*) gate_buf (buffer 1))
                 ((constant uint&) len4 (buffer 2))
                 (uint gid thread_position_in_grid))
                (if (>= gid len4) ((return)))
                (decl float4 o (ref out_buf gid))
                (decl float4 g (ref gate_buf gid))
                (decl float4 sig (/ (call float4 1.0) (+ (call float4 1.0) (call exp (neg g)))))
                (set! (ref out_buf gid) (* o sig))))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "stage-msl-gqa-sigmoid-gate-f4 failed Audit0ULP AST lint" fn-name))
    (finalize-staged-kernel "gqa_sigmoid_gate_f4" fn-name q-dim 0 ir #t)))

;;; =========================================================================
;;; 6. Stage IX (ADR-0060) 27B SUPER32 Shared-Prefix Cascade Q-Pack AST Kernel
;;;    Packs 32 linear `(branch, h_sub)` query rows per tile (100% 8/8 AMX
;;;    utilization even for `kv_mul=6`) with bit-exact float4 zero-padding.
;;; =========================================================================

(def (stage-msl-cascade-super32-pack-q-d256 (kv-mul : :fixnum := 6) (head-dim : :fixnum := 256))
  => staged-msl-kernel
  (unless (and (fx= head-dim 256) (fx> kv-mul 0) (fx<= kv-mul 8))
    (error "stage-msl-cascade-super32-pack-q-d256 requires head-dim=256 and kv-mul in [1..8]" kv-mul head-dim))
  (let* ((fn-name (string-append "kont_ast_cascade_super32_pack_q_m" (number->string kv-mul) "_d256"))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct KontCascadeSuperTile
                (uint row_start) (uint row_cnt) (uint q_offset) (uint sh_blks))
              (struct RopeScatterParams
                (uint B) (uint H) (uint KV) (uint n_heads) (uint n_kv_heads) (uint head_dim)
                (uint layer) (uint tokens_per_block) (uint block_stride_elems) (uint max_blocks_per_seq)
                (uint has_bias) (uint rope_neox) (float rope_theta) (uint rope_dim))
              (kernel ,fn-name
                (((device const float4*) Q (buffer 0))
                 ((device const uint*) sorted_rows (buffer 1))
                 ((device const KontCascadeSuperTile*) tiles (buffer 2))
                 ((device float4*) Q_packed (buffer 3))
                 ((constant RopeScatterParams&) p (buffer 4))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup))
                (decl uint kvh (field tgid x))
                (decl uint t_idx (field tgid y))
                (if (>= kvh (field p n_kv_heads)) ((return)))
                (decl KontCascadeSuperTile st (ref tiles t_idx))
                (decl uint h0 (* kvh ,kv-mul))
                (decl uint total_q (* (field st row_cnt) ,kv-mul))
                (decl uint H4 (shr (field p H) 2))
                (for (decl uint idx tid) (< idx 2048) (+= idx 256)
                  (decl uint r (shr idx 6))
                  (decl uint c4 (bit-and idx 63))
                  (decl uint qr (+ (field st q_offset) r))
                  (decl ulong dst (+ (* (+ (* (call ulong kvh) (ul 64)) (call ulong t_idx)) (ul 2048))
                                     (call ulong idx)))
                  (if (< qr total_q)
                    ((decl uint br (ref sorted_rows (+ (field st row_start) (/ qr ,kv-mul))))
                     (decl uint hr (+ h0 (% qr ,kv-mul)))
                     (decl ulong src (+ (* (call ulong br) (call ulong H4))
                                        (* (call ulong hr) (ul 64)) (call ulong c4)))
                     (set! (ref Q_packed dst) (ref Q src)))
                    ((set! (ref Q_packed dst) (call float4 0.0)))))))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "stage-msl-cascade-super32-pack-q-d256 failed Audit0ULP AST lint" fn-name))
    (finalize-staged-kernel "cascade_super32_pack_q_d256" fn-name head-dim 0 ir #t)))

;;; =========================================================================
;;; 7. Complete Stage VII + VIII + IX 27B Main-Battlefield Pure-AST Suite
;;; =========================================================================

(def (stage-msl-27b-ssm-suite)
  => :list
  (list
    (stage-msl-ssm-f32-ab-bm-0ulp 8 48 5120)
    (stage-msl-ssm-f32-ab-bm-0ulp 4 48 5120)
    (stage-msl-ssm-f32-ab-amx32 48 5120)
    (stage-msl-ssm-conv1d-d4-par-0ulp 10240)
    (stage-msl-q2t-amx-27b 8 5120)
    (stage-msl-q2t-amx-27b 16 5120)
    (stage-msl-flash-gqa-s8-merge-d256 256)
    (stage-msl-gqa-split-qg-d256 24 256)
    (stage-msl-gqa-sigmoid-gate-f4 6144)
    (stage-msl-cascade-super32-pack-q-d256 6 256)))
