;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-AST 27B GQA d=256, SUPER32 Cascade Q-Pack & Raw PTQ1_0 TG-LUT MSL Ops
;;; (`kernel/tile-pipeline/features/decode-ssm-ast/ssm-ast-ops.ss`, split from `ssm-ast.ss`).
;;;
;;; Re-exported transparently by `kernel/tile-pipeline/features/decode-ssm-ast/ssm-ast.ss`:
;;;   5. `stage-msl-flash-gqa-s8-merge-d256`, `stage-msl-gqa-split-qg-d256`,
;;;      `stage-msl-gqa-sigmoid-gate-f4` (ADR-0058 Output-Gated GQA d=256).
;;;   6. `stage-msl-cascade-super32-pack-q-d256` (ADR-0060 SUPER32 Cascade).
;;;   7. `stage-msl-raw-ptq1-gemm-bm4-tglut`,
;;;      `stage-msl-raw-ptq1-fused-swiglu-bm4-tglut` (ADR-0061 Raw PTQ1_0).

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra)

(export stage-msl-flash-gqa-s8-merge-d256
        stage-msl-gqa-split-qg-d256
        stage-msl-gqa-sigmoid-gate-f4
        stage-msl-cascade-super32-pack-q-d256
        stage-msl-raw-ptq1-gemm-bm4-tglut
        stage-msl-raw-ptq1-fused-swiglu-bm4-tglut
        ;; 5-Backend Portable S-Tile-Lang Prototypes (Metal/CUDA/ROCm/Vulkan/Ascend)
        FusedSplitQgNormRopeTileOp.
        FlashGqaSplitMergeTileOp.
        +ssm-ast-s-tile-op-catalog+
        emit-ssm-ast-s-tile-ops-ast)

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
                (uint has_bias) (uint rope_neox) (float rope_theta) (uint rope_dim)
                (uint swa_window) (uint k_eq_v)
                (float attn_softcap) (uint _pad_sc))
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
                (uint has_bias) (uint rope_neox) (float rope_theta) (uint rope_dim)
                (uint swa_window) (uint k_eq_v)
                (float attn_softcap) (uint _pad_sc))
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
;;; 7. Stage X-3 (ADR-0061) Pure-AST Raw PTQ1_0 (1.75 bpw) BM=4 TG-LUT Kernels
;;;    Eliminates +768 MiB `.q2t` sidecar RAM on 27B (2.5 KiB TG-LUT SRAM,
;;;    zero `floor()`, half2 vectorized loads, literal B=1 == B=2..4 exact).
;;; =========================================================================

(def (ptq1-ast-lut-init-stmts)
  `((for (decl uint i tid) (< i 256) (+= i 128)
      (decl half t0 (call half (- (call int (shr (* (bit-and (* i 1) 255) 3) 8)) 1)))
      (decl half t1 (call half (- (call int (shr (* (bit-and (* i 3) 255) 3) 8)) 1)))
      (decl half t2 (call half (- (call int (shr (* (bit-and (* i 9) 255) 3) 8)) 1)))
      (decl half t3 (call half (- (call int (shr (* (bit-and (* i 27) 255) 3) 8)) 1)))
      (decl half t4 (call half (- (call int (shr (* (bit-and (* i 81) 255) 3) 8)) 1)))
      (set! (ref lut4 i) (call half4 t0 t1 t2 t3))
      (set! (ref lut1 i) t4))
    (tg-barrier)))

(def (stage-msl-raw-ptq1-gemm-bm4-tglut (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-msl-raw-ptq1-gemm-bm4-tglut requires k-dim multiple of 128" k-dim))
  (let* ((fn-name (string-append "kont_ast_raw_ptq1_gemm_bm4_tglut_k" (number->string k-dim)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct Ptq1X3Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
              (kernel ,fn-name
                (((device const half*) Ah (buffer 0))
                 ((device const uchar*) W (buffer 1))
                 ((device float*) C (buffer 2))
                 ((constant Ptq1X3Params&) p (buffer 3))
                 (uint3 tgid threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup)
                 (uint sgid simdgroup_index_in_threadgroup)
                 (uint lane thread_index_in_simdgroup))
                (tg-array half4 lut4 256)
                (tg-array half  lut1 256)
                ,@(ptq1-ast-lut-init-stmts)
                (const-decl uint b0 (* (field tgid y) 4))
                (const-decl uint r0 (+ (* (field tgid x) 8) (* sgid 2)))
                (if (or (>= b0 (field p B)) (>= r0 (field p N))) ((return)))
                (const-decl uint nb (field p nb))
                (const-decl uint bn (call min 4 (- (field p B) b0)))
                (const-decl bool has1 (< (+ r0 1) (field p N)))
                (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
                (const-decl uint ix (shr lane 3))
                (const-decl uint it (bit-and lane 7))
                (const-decl uint trit_k (shr it 1))
                (decl (device const uchar*) W0 (+ W (* (call ulong r0) row_bytes)))
                (decl (device const uchar*) W1 (?: has1 (+ W0 row_bytes) W0))
                (array-decl float a0 4)
                (array-decl float a1 4)
                (unroll-for b 4 (set! (ref a0 b) 0.0) (set! (ref a1 b) 0.0))
                (for (decl uint ib ix) (< ib nb) (+= ib 4)
                  (decl ulong boff (* (call ulong ib) (ul 28)))
                  (decl (device const uchar*) bp0 (+ W0 boff))
                  (decl ushort q0 (deref-cast (device const ushort*) (+ bp0 (* 2 it))))
                  (decl uint w0_b0 (bit-and q0 255))
                  (decl uint w0_b1 (shr q0 8))
                  (decl uint w0_b2 (ref bp0 (+ 16 it)))
                  (decl uint w0_b3 (ref bp0 (+ 24 (bit-and it 1))))
                  (decl float d0 (call float (deref-cast (device const half*) (+ bp0 26))))
                  (decl half4 p0 (ref lut4 w0_b0))
                  (decl half4 p1 (ref lut4 w0_b1))
                  (decl half4 p2 (ref lut4 w0_b2))
                  (decl half4 p3 (call half4 (ref lut1 w0_b0) (ref lut1 w0_b1) (ref lut1 w0_b2) (ref (ref lut4 w0_b3) trit_k)))
                  (decl (device const uchar*) bp1 (+ W1 boff))
                  (decl ushort q1 (deref-cast (device const ushort*) (+ bp1 (* 2 it))))
                  (decl uint w1_b0 (bit-and q1 255))
                  (decl uint w1_b1 (shr q1 8))
                  (decl uint w1_b2 (ref bp1 (+ 16 it)))
                  (decl uint w1_b3 (ref bp1 (+ 24 (bit-and it 1))))
                  (decl float d1 (call float (deref-cast (device const half*) (+ bp1 26))))
                  (decl half4 q0h (ref lut4 w1_b0))
                  (decl half4 q1h (ref lut4 w1_b1))
                  (decl half4 q2h (ref lut4 w1_b2))
                  (decl half4 q3h (call half4 (ref lut1 w1_b0) (ref lut1 w1_b1) (ref lut1 w1_b2) (ref (ref lut4 w1_b3) trit_k)))
                  (unroll-for b 4
                    (if (< b bn)
                      ((decl (device const half*) yb (+ Ah (* (call ulong (+ b0 b)) (call ulong (field p K))) (* (call ulong ib) (ul 128))))
                       (decl (device const half2*) yb2 (cast (device const half2*) yb))
                       (decl half2 v0 (ref yb2 it))
                       (decl half2 v1 (ref yb2 (+ it 8)))
                       (decl half2 v2 (ref yb2 (+ it 16)))
                       (decl half2 v3 (ref yb2 (+ it 24)))
                       (decl half2 v4 (ref yb2 (+ it 32)))
                       (decl half4 y0a (call half4 (field v0 x) (field v1 x) (field v2 x) (field v3 x)))
                       (decl half4 y1a (call half4 (field v0 y) (field v1 y) (field v2 y) (field v3 y)))
                       (decl half4 y2a (call half4 (ref yb (+ 80 it)) (ref yb (+ 88 it)) (ref yb (+ 96 it)) (ref yb (+ 104 it))))
                       (decl half4 yrem (call half4 (field v4 x) (field v4 y) (ref yb (+ 112 it)) (ref yb (+ 120 it))))
                       (decl float4 acc0 (* (call float4 p0) (call float4 y0a)))
                       (set! acc0 (fma (call float4 p1) (call float4 y1a) acc0))
                       (set! acc0 (fma (call float4 p2) (call float4 y2a) acc0))
                       (set! acc0 (fma (call float4 p3) (call float4 yrem) acc0))
                       (+= (ref a0 b) (* d0 (+ (+ (field acc0 x) (field acc0 y)) (+ (field acc0 z) (field acc0 w)))))
                       (if has1
                         ((decl float4 acc1 (* (call float4 q0h) (call float4 y0a)))
                          (set! acc1 (fma (call float4 q1h) (call float4 y1a) acc1))
                          (set! acc1 (fma (call float4 q2h) (call float4 y2a) acc1))
                          (set! acc1 (fma (call float4 q3h) (call float4 yrem) acc1))
                          (+= (ref a1 b) (* d1 (+ (+ (field acc1 x) (field acc1 y)) (+ (field acc1 z) (field acc1 w)))))))))))
                (unroll-for b 4
                  (decl float t0 (call simd_sum (ref a0 b)))
                  (decl float t1 (call simd_sum (ref a1 b)))
                  (if (and (== lane 0) (< b bn))
                    ((set! (ref C (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong r0))) t0)
                     (if has1 ((set! (ref C (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong (+ r0 1)))) t1))))))))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "stage-msl-raw-ptq1-gemm-bm4-tglut failed Audit0ULP AST lint" fn-name))
    (finalize-staged-kernel "raw_ptq1_gemm_bm4_tglut" fn-name k-dim 2560 ir #t)))

(def (stage-msl-raw-ptq1-fused-swiglu-bm4-tglut (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-msl-raw-ptq1-fused-swiglu-bm4-tglut requires k-dim multiple of 128" k-dim))
  (let* ((fn-name (string-append "kont_ast_raw_ptq1_fused_swiglu_bm4_tglut_k" (number->string k-dim)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct Ptq1X3Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
              (kernel ,fn-name
                (((device const half*) Ah (buffer 0))
                 ((device const uchar*) Wg (buffer 1))
                 ((device const uchar*) Wu (buffer 2))
                 ((device float*) C (buffer 3))
                 ((constant Ptq1X3Params&) p (buffer 4))
                 (uint3 tgid threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup)
                 (uint sgid simdgroup_index_in_threadgroup)
                 (uint lane thread_index_in_simdgroup))
                (tg-array half4 lut4 256)
                (tg-array half  lut1 256)
                ,@(ptq1-ast-lut-init-stmts)
                (const-decl uint b0 (* (field tgid y) 4))
                (const-decl uint r0 (+ (* (field tgid x) 4) sgid))
                (if (or (>= b0 (field p B)) (>= r0 (field p N))) ((return)))
                (const-decl uint nb (field p nb))
                (const-decl uint bn (call min 4 (- (field p B) b0)))
                (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
                (const-decl uint ix (shr lane 3))
                (const-decl uint it (bit-and lane 7))
                (const-decl uint trit_k (shr it 1))
                (decl (device const uchar*) wg (+ Wg (* (call ulong r0) row_bytes)))
                (decl (device const uchar*) wu (+ Wu (* (call ulong r0) row_bytes)))
                (array-decl float ag 4)
                (array-decl float au 4)
                (unroll-for b 4 (set! (ref ag b) 0.0) (set! (ref au b) 0.0))
                (for (decl uint ib ix) (< ib nb) (+= ib 4)
                  (decl ulong boff (* (call ulong ib) (ul 28)))
                  (decl (device const uchar*) bg (+ wg boff))
                  (decl ushort qg (deref-cast (device const ushort*) (+ bg (* 2 it))))
                  (decl uint gb0 (bit-and qg 255))
                  (decl uint gb1 (shr qg 8))
                  (decl uint gb2 (ref bg (+ 16 it)))
                  (decl uint gb3 (ref bg (+ 24 (bit-and it 1))))
                  (decl float dg (call float (deref-cast (device const half*) (+ bg 26))))
                  (decl half4 g0 (ref lut4 gb0))
                  (decl half4 g1 (ref lut4 gb1))
                  (decl half4 g2 (ref lut4 gb2))
                  (decl half4 g3 (call half4 (ref lut1 gb0) (ref lut1 gb1) (ref lut1 gb2) (ref (ref lut4 gb3) trit_k)))
                  (decl (device const uchar*) bu (+ wu boff))
                  (decl ushort qu (deref-cast (device const ushort*) (+ bu (* 2 it))))
                  (decl uint ub0 (bit-and qu 255))
                  (decl uint ub1 (shr qu 8))
                  (decl uint ub2 (ref bu (+ 16 it)))
                  (decl uint ub3 (ref bu (+ 24 (bit-and it 1))))
                  (decl float du (call float (deref-cast (device const half*) (+ bu 26))))
                  (decl half4 u0 (ref lut4 ub0))
                  (decl half4 u1 (ref lut4 ub1))
                  (decl half4 u2 (ref lut4 ub2))
                  (decl half4 u3 (call half4 (ref lut1 ub0) (ref lut1 ub1) (ref lut1 ub2) (ref (ref lut4 ub3) trit_k)))
                  (unroll-for b 4
                    (if (< b bn)
                      ((decl (device const half*) yb (+ Ah (* (call ulong (+ b0 b)) (call ulong (field p K))) (* (call ulong ib) (ul 128))))
                       (decl (device const half2*) yb2 (cast (device const half2*) yb))
                       (decl half2 v0 (ref yb2 it))
                       (decl half2 v1 (ref yb2 (+ it 8)))
                       (decl half2 v2 (ref yb2 (+ it 16)))
                       (decl half2 v3 (ref yb2 (+ it 24)))
                       (decl half2 v4 (ref yb2 (+ it 32)))
                       (decl half4 y0a (call half4 (field v0 x) (field v1 x) (field v2 x) (field v3 x)))
                       (decl half4 y1a (call half4 (field v0 y) (field v1 y) (field v2 y) (field v3 y)))
                       (decl half4 y2a (call half4 (ref yb (+ 80 it)) (ref yb (+ 88 it)) (ref yb (+ 96 it)) (ref yb (+ 104 it))))
                       (decl half4 yrem (call half4 (field v4 x) (field v4 y) (ref yb (+ 112 it)) (ref yb (+ 120 it))))
                       (decl float4 accg (* (call float4 g0) (call float4 y0a)))
                       (set! accg (fma (call float4 g1) (call float4 y1a) accg))
                       (set! accg (fma (call float4 g2) (call float4 y2a) accg))
                       (set! accg (fma (call float4 g3) (call float4 yrem) accg))
                       (+= (ref ag b) (* dg (+ (+ (field accg x) (field accg y)) (+ (field accg z) (field accg w)))))
                       (decl float4 accu (* (call float4 u0) (call float4 y0a)))
                       (set! accu (fma (call float4 u1) (call float4 y1a) accu))
                       (set! accu (fma (call float4 u2) (call float4 y2a) accu))
                       (set! accu (fma (call float4 u3) (call float4 yrem) accu))
                       (+= (ref au b) (* du (+ (+ (field accu x) (field accu y)) (+ (field accu z) (field accu w)))))))))
                (unroll-for b 4
                  (decl float tg (call simd_sum (ref ag b)))
                  (decl float tu (call simd_sum (ref au b)))
                  (if (and (== lane 0) (< b bn))
                    ((set! (ref C (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong r0)))
                           (* (/ tg (+ 1.0 (call exp (neg tg)))) tu)))))))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "stage-msl-raw-ptq1-fused-swiglu-bm4-tglut failed Audit0ULP AST lint" fn-name))
    (finalize-staged-kernel "raw_ptq1_fused_swiglu_bm4_tglut" fn-name k-dim 2560 ir #t)))

;; ===========================================================================
;; 5-Backend Portable S-Tile-Lang IR Prototypes (Metal/CUDA/ROCm/Vulkan/Ascend)
;; ===========================================================================

(.def (FusedSplitQgNormRopeTileOp. self [TileOpBase.])
  op-family: 'hybrid-ssm-norm-rope
  feature-name: 'decode-ssm-ast
  impl-name: 'fused-splitqg-norm-rope-s-tile
  op-kind: 'fused-splitqg-norm-rope dtype-sym: 'f32 qname: "f32" pso-prefix: "kont_stile_ssm"
  bm: 1 bn: 256 bk: 256 bank-pad: 0 warps: 1 min-batch: 1 max-batch: 4096
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "kont_stile_fused_splitqg_norm_rope"
  .emit-ast: (.@ STileLang. .emit-fused-norm-rope))

(.def (FlashGqaSplitMergeTileOp. self [TileOpBase.])
  op-family: 'flash-gqa-split-merge
  feature-name: 'decode-ssm-ast
  impl-name: 'flash-gqa-split-merge-s-tile
  op-kind: 'flash-gqa-split-merge dtype-sym: 'f32 qname: "f32" pso-prefix: "kont_stile_gqa"
  bm: 1 bn: 256 bk: 8 bank-pad: 0 warps: 1 min-batch: 1 max-batch: 4096
  sram-bytes: 64 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "kont_stile_flash_gqa_split_merge"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'kont_stile_flash_gqa_split_merge
        ((ro float split_o 0) (ro float split_m 1) (ro float split_l 2) (rw float out 3)
         (const uint B 4) (const uint n_heads 5) (const uint head_dim 6) (const uint n_splits 7))
        (decl uint h (gid-x))
        (decl uint b (gid-y))
        (if (or (>= b B) (>= h n_heads)) ((return)))
        (local-array float smem_sc 16)
        (decl ulong bh (+ (* (call ulong b) (call ulong n_heads)) (call ulong h)))
        ;; Exact log-sum-exp max-merge across split partitions in FP32
        (decl float g_max (f -1.0e30))
        (for (decl uint s (u 0)) (< s n_splits) (++ s)
          (decl ulong ms_idx (+ (* bh (call ulong n_splits)) (call ulong s)))
          (decl float l_s (ref split_l ms_idx))
          (decl float m_s (ref split_m ms_idx))
          (if (and (> l_s (f 0.0)) (> m_s g_max))
            ((set! g_max m_s))))
        (decl float g_sum (f 0.0))
        (for (decl uint s (u 0)) (< s n_splits) (++ s)
          (decl ulong ms_idx (+ (* bh (call ulong n_splits)) (call ulong s)))
          (decl float l_s (ref split_l ms_idx))
          (decl float sc (?: (> l_s (f 0.0)) (call exp (- (ref split_m ms_idx) g_max)) (f 0.0)))
          (if (== tid (u 0))
            ((set! (ref smem_sc (bit-and s (u 15))) sc)))
          (+= g_sum (* l_s sc)))
        (barrier)
        (decl float inv_l (/ (f 1.0) (?: (> g_sum (f 1.0e-12)) g_sum (f 1.0))))
        (for (decl uint d tid) (< d head_dim) (+= d (u 32))
          (decl float acc (f 0.0))
          (for (decl uint s (u 0)) (< s n_splits) (++ s)
            (decl ulong ms_idx (+ (* bh (call ulong n_splits)) (call ulong s)))
            (decl float l_s (ref split_l ms_idx))
            (if (> l_s (f 0.0))
              ((decl ulong o_idx (+ (* ms_idx (call ulong head_dim)) (call ulong d)))
               (+= acc (* (ref split_o o_idx) (ref smem_sc (bit-and s (u 15))))))))
          (set! (ref out (+ (* bh (call ulong head_dim)) (call ulong d)))
                (* acc inv_l))))))

(def +ssm-ast-s-tile-op-catalog+
  (list FusedSplitQgNormRopeTileOp. FlashGqaSplitMergeTileOp.))

(def (emit-ssm-ast-s-tile-ops-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +ssm-ast-s-tile-op-catalog+))
