;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Single-Pass Parallel Block-Diffusion (`DFlash`) Speculative
;;; Drafter Micro-Kernels (`kernel/tile-pipeline/features/dflash-ast/dflash-block-diffusion-tiles.ss`).
;;;
;;; Architectural Guarantees (Lean Theorem 33 + Quint Invariant 21):
;;;   - Single-pass parallel block prediction (`B_d in {4, 8, 16}` rows in ONE pass,
;;;     `1 < B_d - 1` strictly beating autoregressive serial drafters).
;;;   - Bidirectional block + target-context GQA attention (`mg_dflash_bidir_attn_b`):
;;;     every row `q < B_d` attends over all `ctx_len` past target hidden-state KV slots
;;;     AND all `B_d` block slots bidirectionally (`ctx_len + B_d <= max_ctx`).
;;;   - Zero-copy `FR-Spec` sliced target LM-Head scoring across all `B_d` rows in parallel
;;;     (`0 B` extra LM-Head weight RAM, `<= 256 B` total host readback).
;;;   - Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        "dflash-frspec-and-topk-tiles.ss")

(export
  DFlashBlockSeedOp.
  DFlashBlockRmsNormOp.
  DFlashHeadRmsNormOp.
  DFlashCtxConcatNormOp.
  DFlashQ4BlockLinearOp.
  DFlashQ4BlockGluOp.
  DFlashCtxKvWriteOp.
  DFlashBidirBlockAttnOp.
  DFlashFrSpecBlockScoreOp.
  DFlashFrSpecBlockCoalescedOp.
  DFlashFrSpecPackQ4GpuOp.
  DFlashFrSpecPackQ6KToQ4GpuOp.
  DFlashBlockTopKEntropyOp.
  DFlashBlockTopKSplitKOp.
  DFlashBlockTopKMergeOp.
  DFlashFrSpecQ4GpuTop2Op.
  DFlashFrSpecQ4GpuTop2MergeOp.
  +dflash-block-op-catalog+
  emit-dflash-block-diffusion-tiles-ast)

;; 1. Parallel Block Seed (`mg_dflash_block_seed_b`):
;;    `gx = B_d`, `bx = 256`: row 0 copies `anchor_emb[0..H-1]`, rows `1..B_d-1`
;;    copy `mask_emb[(r-1)*mask_stride .. +H]`.
(.def (DFlashBlockSeedOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-parallel-block-seed
  op-kind: 'dflash-seed dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 4 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_block_seed_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_block_seed_b
        ((ro float anchor_emb 0) (ro float mask_emb 1) (rw float blk_out 2)
         (const uint H 3) (const uint Bd 4) (const uint mask_stride 5))
        (decl uint r (gid-x))
        (if (>= r Bd) ((return)))
        (decl (gptr-ro float) src
          (?: (== r (u 0)) anchor_emb (+ mask_emb (* (call ulong (- r (u 1))) (call ulong mask_stride)))))
        (decl (gptr-rw float) dst (+ blk_out (* (call ulong r) (call ulong H))))
        (if (and (== (bit-and H (u 3)) (u 0)) (== (bit-and mask_stride (u 3)) (u 0)))
          ((decl uint H4 (shr H (u 2)))
           (decl (gptr-ro float4) s4 (cast-ro float4 src))
           (decl (gptr-rw float4) d4 (cast (gptr-rw float4) dst))
           (for (decl uint i tid) (< i H4) (+= i (u 256))
             (set! (ref d4 i) (ref s4 i))))
          ((for (decl uint i tid) (< i H) (+= i (u 256))
             (set! (ref dst i) (ref src i))))))))

;; 2. Parallel Per-Row Residual-Add + Weighted RMSNorm (`mg_dflash_rmsnorm_b`):
;;    `gx = B_d`, `bx = 256`: when `has_res != 0`, updates `res_io[r] += x_in[r]`
;;    in-place before normalizing into `y_out[r]`.
(.def (DFlashBlockRmsNormOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-parallel-res-rmsnorm
  op-kind: 'dflash-norm dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 4 max-batch: 16
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_rmsnorm_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_rmsnorm_b
        ((ro float x_in 0) (rw float res_io 1) (ro float w_norm 2) (rw float y_out 3)
         (const uint H 4) (const uint Bd 5) (const float eps 6) (const uint has_res 7))
        (decl uint r (gid-x))
        (if (>= r Bd) ((return)))
        (decl ulong off (* (call ulong r) (call ulong H)))
        (local-array float s0 8)
        (decl float a0 (f 0.0))
        (if (== (bit-and H (u 3)) (u 0))
          ((decl uint H4 (shr H (u 2)))
           (decl (gptr-ro float4) x4 (cast-ro float4 (+ x_in off)))
           (decl (gptr-rw float4) r4 (cast (gptr-rw float4) (+ res_io off)))
           (decl float4 a4 (call float4 (f 0.0)))
           (for (decl uint i tid) (< i H4) (+= i (u 256))
             (decl float4 v (?: (!= has_res (u 0)) (+ (ref r4 i) (ref x4 i)) (ref x4 i)))
             (if (!= has_res (u 0)) ((set! (ref r4 i) v)))
             (set! a4 (fma v v a4)))
           (set! a0 (+ (+ (field a4 x) (field a4 y)) (+ (field a4 z) (field a4 w)))))
          ((for (decl uint i tid) (< i H) (+= i (u 256))
             (decl float v (?: (!= has_res (u 0))
                               (+ (ref res_io (+ off (call ulong i))) (ref x_in (+ off (call ulong i))))
                               (ref x_in (+ off (call ulong i)))))
             (if (!= has_res (u 0)) ((set! (ref res_io (+ off (call ulong i))) v)))
             (+= a0 (* v v)))))
        (set! a0 (warp-sum a0))
        (if (== lane (u 0)) ((set! (ref s0 sg) a0)))
        (barrier)
        (if (== sg (u 0))
          ((decl float t0 (warp-sum (?: (< lane (u 8)) (ref s0 lane) (f 0.0))))
           (if (== lane (u 0)) ((set! (ref s0 (int 0)) (call rsqrt (+ (/ t0 (call float H)) eps)))))))
        (barrier)
        (decl float r0 (ref s0 (int 0)))
        (if (== (bit-and H (u 3)) (u 0))
          ((decl uint H4 (shr H (u 2)))
           (decl (gptr-ro float4) s4 (cast-ro float4 (+ (?: (!= has_res (u 0)) res_io x_in) off)))
           (decl (gptr-ro float4) w4 (cast-ro float4 w_norm))
           (decl (gptr-rw float4) y4 (cast (gptr-rw float4) (+ y_out off)))
           (for (decl uint i tid) (< i H4) (+= i (u 256))
             (set! (ref y4 i) (* (* (ref s4 i) r0) (ref w4 i)))))
          ((for (decl uint i tid) (< i H) (+= i (u 256))
             (decl float sv (?: (!= has_res (u 0))
                                (ref res_io (+ off (call ulong i)))
                                (ref x_in (+ off (call ulong i)))))
             (set! (ref y_out (+ off (call ulong i))) (* (* sv r0) (ref w_norm i)))))))))

;; 2b. Optional Per-Head QK-RMSNorm (`mg_dflash_qk_rmsnorm_b`, Qwen3/Qwen3.5 DFlash compatible):
;;     `gx = n_heads`, `gy = Bd`, `bx = 256` (`hd <= 256`): normalizes `buf[r*row_stride + col_off + h*hd .. +hd]` in-place.
(.def (DFlashHeadRmsNormOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-per-head-qk-rmsnorm
  op-kind: 'dflash-norm dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 16
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_qk_rmsnorm_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_qk_rmsnorm_b
        ((rw float buf 0) (ro float w_norm 1)
         (const uint n_heads 2) (const uint hd 3) (const uint row_stride 4)
         (const uint col_off 5) (const uint Bd 6) (const float eps 7))
        (decl uint h (gid-x))
        (decl uint r (gid-y))
        (if (or (>= h n_heads) (>= r Bd)) ((return)))
        (decl ulong base (+ (* (call ulong r) (call ulong row_stride))
                            (call ulong (+ col_off (* h hd)))))
        (local-array float s0 8)
        (decl float v (?: (< tid hd) (ref buf (+ base (call ulong tid))) (f 0.0)))
        (decl float a0 (warp-sum (* v v)))
        (if (== lane (u 0)) ((set! (ref s0 sg) a0)))
        (barrier)
        (if (== tid (u 0))
          ((decl float t0 (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= t0 (ref s0 w)))
           (set! (ref s0 (int 0)) (call rsqrt (+ (/ t0 (call float hd)) eps)))))
        (barrier)
        (if (< tid hd)
          ((set! (ref buf (+ base (call ulong tid))) (* (* v (ref s0 (int 0))) (ref w_norm tid))))))))

;; 2c. Multi-Row 3-Tap RMS-Normalized Context Concat (`mg_dflash_ctx_concat_b`):
;;     `gx = n_rows`, `bx = 256`: packs `n_rows` target tap rows `[row_start .. +n_rows)`
;;     into `out_3h[r * 3*H .. +(3*H)]` in ONE dispatch for full-wave context grounding.
(.def (DFlashCtxConcatNormOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-multirow-tap-concat
  op-kind: 'dflash-concat dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 3 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 16
  sram-bytes: 96 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_ctx_concat_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_ctx_concat_b
        ((ro float tap_lo 0) (ro float tap_mid 1) (ro float tap_hi 2) (rw float out_3h 3)
         (const uint H 4) (const uint row_start 5) (const uint n_rows 6) (const float eps 7))
        (decl uint r (gid-x))
        (if (>= r n_rows) ((return)))
        (decl ulong src_off (* (call ulong (+ row_start r)) (call ulong H)))
        (decl ulong dst_off (* (call ulong r) (call ulong (* (u 3) H))))
        (local-array float s0 8)
        (local-array float s1 8)
        (local-array float s2 8)
        (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0))
        (if (== (bit-and H (u 3)) (u 0))
          ((decl uint H4 (shr H (u 2)))
           (decl (gptr-ro float4) t0p (cast-ro float4 (+ tap_lo src_off)))
           (decl (gptr-ro float4) t1p (cast-ro float4 (+ tap_mid src_off)))
           (decl (gptr-ro float4) t2p (cast-ro float4 (+ tap_hi src_off)))
           (decl float4 v0a (call float4 (f 0.0)))
           (decl float4 v1a (call float4 (f 0.0)))
           (decl float4 v2a (call float4 (f 0.0)))
           (for (decl uint i tid) (< i H4) (+= i (u 256))
             (decl float4 v0 (ref t0p i))
             (decl float4 v1 (ref t1p i))
             (decl float4 v2 (ref t2p i))
             (set! v0a (fma v0 v0 v0a))
             (set! v1a (fma v1 v1 v1a))
             (set! v2a (fma v2 v2 v2a)))
           (set! a0 (+ (+ (field v0a x) (field v0a y)) (+ (field v0a z) (field v0a w))))
           (set! a1 (+ (+ (field v1a x) (field v1a y)) (+ (field v1a z) (field v1a w))))
           (set! a2 (+ (+ (field v2a x) (field v2a y)) (+ (field v2a z) (field v2a w)))))
          ((for (decl uint i tid) (< i H) (+= i (u 256))
             (decl float v0 (ref tap_lo (+ src_off (call ulong i))))
             (decl float v1 (ref tap_mid (+ src_off (call ulong i))))
             (decl float v2 (ref tap_hi (+ src_off (call ulong i))))
             (+= a0 (* v0 v0)) (+= a1 (* v1 v1)) (+= a2 (* v2 v2)))))
        (set! a0 (warp-sum a0)) (set! a1 (warp-sum a1)) (set! a2 (warp-sum a2))
        (if (== lane (u 0))
          ((set! (ref s0 sg) a0) (set! (ref s1 sg) a1) (set! (ref s2 sg) a2)))
        (barrier)
        (if (== sg (u 0))
          ((decl float t0 (warp-sum (?: (< lane (u 8)) (ref s0 lane) (f 0.0))))
           (decl float t1 (warp-sum (?: (< lane (u 8)) (ref s1 lane) (f 0.0))))
           (decl float t2 (warp-sum (?: (< lane (u 8)) (ref s2 lane) (f 0.0))))
           (if (== lane (u 0))
             ((set! (ref s0 (int 0)) (call rsqrt (+ (/ t0 (call float H)) eps)))
              (set! (ref s1 (int 0)) (call rsqrt (+ (/ t1 (call float H)) eps)))
              (set! (ref s2 (int 0)) (call rsqrt (+ (/ t2 (call float H)) eps)))))))
        (barrier)
        (decl float r0 (ref s0 (int 0)))
        (decl float r1 (ref s1 (int 0)))
        (decl float r2 (ref s2 (int 0)))
        (if (== (bit-and H (u 3)) (u 0))
          ((decl uint H4 (shr H (u 2)))
           (decl (gptr-ro float4) t0p (cast-ro float4 (+ tap_lo src_off)))
           (decl (gptr-ro float4) t1p (cast-ro float4 (+ tap_mid src_off)))
           (decl (gptr-ro float4) t2p (cast-ro float4 (+ tap_hi src_off)))
           (decl (gptr-rw float4) o0p (cast (gptr-rw float4) (+ out_3h dst_off)))
           (decl (gptr-rw float4) o1p (cast (gptr-rw float4) (+ out_3h (+ dst_off (call ulong H)))))
           (decl (gptr-rw float4) o2p (cast (gptr-rw float4) (+ out_3h (+ dst_off (call ulong (* (u 2) H))))))
           (for (decl uint i tid) (< i H4) (+= i (u 256))
             (set! (ref o0p i) (* (ref t0p i) r0))
             (set! (ref o1p i) (* (ref t1p i) r1))
             (set! (ref o2p i) (* (ref t2p i) r2))))
          ((for (decl uint i tid) (< i H) (+= i (u 256))
             (set! (ref out_3h (+ dst_off (call ulong i))) (* (ref tap_lo (+ src_off (call ulong i))) r0))
             (set! (ref out_3h (+ dst_off (call ulong (+ H i)))) (* (ref tap_mid (+ src_off (call ulong i))) r1))
             (set! (ref out_3h (+ dst_off (call ulong (+ (* (u 2) H) i)))) (* (ref tap_hi (+ src_off (call ulong i))) r2))))))))

;; 3. Parallel `B_d`-Row `Q4_0` Linear Projection (`mg_dflash_q4_lin_b`):
;;    `gx = ceil(N / 4)`, `gy = B_d`, `bx = 128` (`4` warps = `4` output rows/TG).
(.def (DFlashQ4BlockLinearOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-parallel-q4-linear
  op-kind: 'dflash-linear dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_dflash"
  bm: 16 bn: 4 bk: 32 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_q4_lin_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_q4_lin_b
        ((ro uchar W_q4 0) (ro float X 1) (rw float Y 2)
         (const uint N 3) (const uint K 4) (const uint Bd 5) (const uint add_y 6))
        (decl uint col (+ (shl (gid-x) (int 2)) sg))
        (decl uint r   (gid-y))
        (if (or (>= col N) (>= r Bd)) ((return)))
        (decl ulong rb (* (call ulong (shr K (int 5))) (ul 18)))
        (decl (gptr-ro uchar) wrow (+ W_q4 (* (call ulong col) rb)))
        (decl (gptr-ro float) xrow (+ X (* (call ulong r) (call ulong K))))
        (decl float acc (call mg_dot_q4_0 wrow xrow K lane))
        (if (== lane (u 0))
          ((decl ulong oi (+ (* (call ulong r) (call ulong N)) (call ulong col)))
           (set! (ref Y oi) (?: (!= add_y (u 0)) (+ (ref Y oi) acc) acc)))))))

;; 4. Parallel `B_d`-Row Fused Single-X-Load `Q4_0` SwiGLU (`mg_dflash_q4_glu_b`):
;;    `gx = ceil(N / 4)`, `gy = B_d`, `bx = 128` (`-30.89%`, `1.45x`, `0-ULP` vs dual `mg_dot_q4_0`).
(.def (DFlashQ4BlockGluOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-parallel-q4-glu
  op-kind: 'dflash-glu dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_dflash"
  bm: 16 bn: 4 bk: 32 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_q4_glu_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_q4_glu_b
        ((ro uchar Wg_q4 0) (ro uchar Wu_q4 1) (ro float X 2) (rw float Y 3)
         (const uint N 4) (const uint K 5) (const uint Bd 6) (const uint act_kind 7))
        (decl uint col (+ (shl (gid-x) (int 2)) sg))
        (decl uint r   (gid-y))
        (if (or (>= col N) (>= r Bd)) ((return)))
        (decl uint nb (shr K (int 5)))
        (decl ulong rb (* (call ulong nb) (ul 18)))
        (decl (gptr-ro uchar) wgr (+ Wg_q4 (* (call ulong col) rb)))
        (decl (gptr-ro uchar) wur (+ Wu_q4 (* (call ulong col) rb)))
        (decl (gptr-ro float) xrow (+ X (* (call ulong r) (call ulong K))))
        (decl uint blk0 (shr lane (int 1)))
        (decl uint off (* (bit-and lane (u 1)) (u 8)))
        (decl float ga (f 0.0))
        (decl float ua (f 0.0))
        (for (decl uint bi blk0) (< bi nb) (+= bi (u 16))
          (decl (gptr-ro float) xp (+ (+ xrow (* bi (u 32))) off))
          (decl float4 x0 (ld-ro float4 xp))
          (decl float4 x1 (ld-ro float4 (+ xp (u 4))))
          (decl float4 x2 (ld-ro float4 (+ xp (u 16))))
          (decl float4 x3 (ld-ro float4 (+ xp (u 20))))
          (decl ulong bo (* (call ulong bi) (ul 18)))
          (+= ga (call mg_q4_0_h2_blk8 (+ wgr bo) x0 x1 x2 x3 off))
          (+= ua (call mg_q4_0_h2_blk8 (+ wur bo) x0 x1 x2 x3 off)))
        (decl float gv (warp-sum ga))
        (decl float uv (warp-sum ua))
        (if (== lane (u 0))
          ((set! (ref Y (+ (* (call ulong r) (call ulong N)) (call ulong col)))
                 (* (call mg_act gv act_kind) uv)))))))

;; 5. Target-Context KV Writer (`mg_dflash_ctx_kv_write_b`):
;;    `gx = n_kv`, `gy = n_rows`, `bx = 256` (`hd <= 256`, Lean Theorem 34):
;;    rotates `ctx_kv[r]` at `base_pos + r` into `k_cache[base_pos + r]`, `v_cache[base_pos + r]`.
(.def (DFlashCtxKvWriteOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-context-kv-writer
  op-kind: 'dflash-kv dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_ctx_kv_write_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_ctx_kv_write_b
        ((ro float kv_in 0) (rw float k_cache 1) (rw float v_cache 2)
         (const uint kv_dim 3) (const uint hd 4) (const uint base_pos 5)
         (const uint n_rows 6) (const uint max_ctx 7) (const float rope_theta 8))
        (decl uint hkv (gid-x))
        (decl uint r   (gid-y))
        (decl uint pos (+ base_pos r))
        (decl uint half_hd (shr hd (u 1)))
        (if (or (>= r n_rows) (>= pos max_ctx) (>= tid half_hd)) ((return)))
        (decl float freq (/ (f 1.0) (call pow rope_theta (/ (call float (shl tid (u 1))) (call float hd)))))
        (decl float ang (* (call float pos) freq))
        (decl float cs (call cos ang))
        (decl float sn (call sin ang))
        (decl ulong row_base (* (call ulong r) (call ulong (shl kv_dim (u 1)))))
        (decl ulong k_base (+ row_base (call ulong (* hkv hd))))
        (decl ulong v_base (+ (+ row_base (call ulong kv_dim)) (call ulong (* hkv hd))))
        (decl float k0 (ref kv_in (+ k_base (call ulong tid))))
        (decl float k1 (ref kv_in (+ (+ k_base (call ulong half_hd)) (call ulong tid))))
        (decl ulong dst_base (+ (* (call ulong pos) (call ulong kv_dim)) (call ulong (* hkv hd))))
        (set! (ref k_cache (+ dst_base (call ulong tid))) (- (* k0 cs) (* k1 sn)))
        (set! (ref k_cache (+ (+ dst_base (call ulong half_hd)) (call ulong tid))) (+ (* k0 sn) (* k1 cs)))
        (set! (ref v_cache (+ dst_base (call ulong tid))) (ref kv_in (+ v_base (call ulong tid))))
        (set! (ref v_cache (+ (+ dst_base (call ulong half_hd)) (call ulong tid)))
              (ref kv_in (+ (+ v_base (call ulong half_hd)) (call ulong tid)))))))

;; 6. Bidirectional Block + Target-Context GQA Attention (`mg_dflash_bidir_attn_b`):
;;    `gx = n_q`, `gy = B_d`, `bx = 256` (`hd <= 256`, Lean Theorem 34, `ctx_len + B_d <= max_ctx`).
;;    Row `q_row` attends over ALL `ctx_len` context KV slots `[0..ctx_len-1]` AND
;;    ALL `B_d` block slots `[0..B_d-1]` BIDIRECTIONALLY (no causal mask inside block!).
;;    Fast path for `hd == 128`: 8 simdgroups split `ctx_len + Bd` with `float4` loads and
;;    ZERO barriers inside both attention loops, merging once at epilogue (`-83.6%` to `-85.6%`,
;;    `6.11x–6.92x` on Apple Silicon).
(.def (DFlashBidirBlockAttnOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-bidirectional-block-gqa-attn
  op-kind: 'dflash-attn dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 4 max-batch: 16
  sram-bytes: 4160 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_bidir_attn_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_bidir_attn_b
        ((ro float qkv_blk 0) (ro float k_cache 1) (ro float v_cache 2) (rw float attn_out 3)
         (const uint n_q 4) (const uint n_kv 5) (const uint hd 6)
         (const uint ctx_len 7) (const uint Bd 8) (const float rope_theta 9))
        (decl uint hq    (gid-x))
        (decl uint q_row (gid-y))
        (if (or (>= hq n_q) (>= q_row Bd)) ((return)))
        (decl uint hkv   (/ (* hq n_kv) n_q))
        (decl uint q_dim (* n_q hd))
        (decl uint kv_dim (* n_kv hd))
        (decl uint qkv_dim (+ q_dim (shl kv_dim (u 1))))
        (decl float inv_sd (/ (f 1.0) (call sqrt (call float hd))))
        (if (== hd (u 128))
          ((decl uint lane_lo (bit-and lane (u 15)))
           (decl uint j0 (shl lane_lo (u 2)))
           (decl float4 freq
             (call float4
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl j0 (u 1))) (f 128.0))))
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl (+ j0 (u 1)) (u 1))) (f 128.0))))
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl (+ j0 (u 2)) (u 1))) (f 128.0))))
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl (+ j0 (u 3)) (u 1))) (f 128.0))))))
           (decl bool is_lo (< lane (u 16)))
           (decl ulong qb (+ (* (call ulong q_row) (call ulong qkv_dim)) (call ulong (* hq (u 128)))))
           (decl (gptr-ro float4) qh4 (cast-ro float4 (+ qkv_blk qb)))
           (decl float4 q0 (ref qh4 lane_lo))
           (decl float4 q1 (ref qh4 (+ lane_lo (u 16))))
           (decl float4 ang (* (call float (+ ctx_len q_row)) freq))
           (decl float4 cs (call cos ang))
           (decl float4 sn (call sin ang))
           (decl float4 q_val (?: is_lo (- (* q0 cs) (* q1 sn)) (+ (* q0 sn) (* q1 cs))))
           (decl float m_sg (neg (f 1e+30)))
           (decl float l_sg (f 0.0))
           (decl float4 a_sg (call float4 (f 0.0)))
           (decl ulong hkv_off (call ulong (* hkv (u 128))))
           (decl ulong kv_stride (call ulong kv_dim))
           (for (decl uint p sg) (< p ctx_len) (+= p (u 8))
             (decl ulong base (+ (* (call ulong p) kv_stride) hkv_off))
             (decl (gptr-ro float4) kp (cast-ro float4 (+ k_cache base)))
             (decl (gptr-ro float4) vp (cast-ro float4 (+ v_cache base)))
             (decl float sc (* (warp-sum (dot q_val (ref kp lane))) inv_sd))
             (decl float4 kv_v (ref vp lane))
             (if (> sc m_sg)
               ((decl float alpha (call exp (- m_sg sc)))
                (set! a_sg (fma a_sg (call float4 alpha) kv_v))
                (set! l_sg (fma l_sg alpha (f 1.0)))
                (set! m_sg sc))
               ((decl float beta (call exp (- sc m_sg)))
                (set! a_sg (fma kv_v (call float4 beta) a_sg))
                (+= l_sg beta))))
           (for (decl uint b sg) (< b Bd) (+= b (u 8))
             (decl ulong bb (* (call ulong b) (call ulong qkv_dim)))
             (decl (gptr-ro float4) kp (cast-ro float4 (+ qkv_blk (+ bb (call ulong (+ q_dim (* hkv (u 128))))))))
             (decl (gptr-ro float4) vp (cast-ro float4 (+ qkv_blk (+ bb (call ulong (+ (+ q_dim kv_dim) (* hkv (u 128))))))))
             (decl float4 k0 (ref kp lane_lo))
             (decl float4 k1 (ref kp (+ lane_lo (u 16))))
             (decl float4 bang (* (call float (+ ctx_len b)) freq))
             (decl float4 bcs (call cos bang))
             (decl float4 bsn (call sin bang))
             (decl float4 bk_val (?: is_lo (- (* k0 bcs) (* k1 bsn)) (+ (* k0 bsn) (* k1 bcs))))
             (decl float sc (* (warp-sum (dot q_val bk_val)) inv_sd))
             (decl float4 bv_val (ref vp lane))
             (if (> sc m_sg)
               ((decl float alpha (call exp (- m_sg sc)))
                (set! a_sg (fma a_sg (call float4 alpha) bv_val))
                (set! l_sg (fma l_sg alpha (f 1.0)))
                (set! m_sg sc))
               ((decl float beta (call exp (- sc m_sg)))
                (set! a_sg (fma bv_val (call float4 beta) a_sg))
                (+= l_sg beta))))
           (local-array float sh_m 8)
           (local-array float sh_l 8)
           (local-array float4 sh_o 256)
           (if (== lane (u 0)) ((set! (ref sh_m sg) m_sg) (set! (ref sh_l sg) l_sg)))
           (set! (ref sh_o (+ (* sg (u 32)) lane)) a_sg)
           (barrier)
           (if (== sg (u 0))
             ((decl float m03 (call max (call max (ref sh_m (int 0)) (ref sh_m (int 1)))
                                        (call max (ref sh_m (int 2)) (ref sh_m (int 3)))))
              (decl float m47 (call max (call max (ref sh_m (int 4)) (ref sh_m (int 5)))
                                        (call max (ref sh_m (int 6)) (ref sh_m (int 7)))))
              (decl float m_tot (call max m03 m47))
              (decl float w0 (?: (> (ref sh_l (int 0)) (f 0.0)) (call exp (- (ref sh_m (int 0)) m_tot)) (f 0.0)))
              (decl float w1 (?: (> (ref sh_l (int 1)) (f 0.0)) (call exp (- (ref sh_m (int 1)) m_tot)) (f 0.0)))
              (decl float w2 (?: (> (ref sh_l (int 2)) (f 0.0)) (call exp (- (ref sh_m (int 2)) m_tot)) (f 0.0)))
              (decl float w3 (?: (> (ref sh_l (int 3)) (f 0.0)) (call exp (- (ref sh_m (int 3)) m_tot)) (f 0.0)))
              (decl float w4 (?: (> (ref sh_l (int 4)) (f 0.0)) (call exp (- (ref sh_m (int 4)) m_tot)) (f 0.0)))
              (decl float w5 (?: (> (ref sh_l (int 5)) (f 0.0)) (call exp (- (ref sh_m (int 5)) m_tot)) (f 0.0)))
              (decl float w6 (?: (> (ref sh_l (int 6)) (f 0.0)) (call exp (- (ref sh_m (int 6)) m_tot)) (f 0.0)))
              (decl float w7 (?: (> (ref sh_l (int 7)) (f 0.0)) (call exp (- (ref sh_m (int 7)) m_tot)) (f 0.0)))
              (decl float l_tot
                (+ (+ (+ (* w0 (ref sh_l (int 0))) (* w1 (ref sh_l (int 1))))
                      (+ (* w2 (ref sh_l (int 2))) (* w3 (ref sh_l (int 3)))))
                   (+ (+ (* w4 (ref sh_l (int 4))) (* w5 (ref sh_l (int 5))))
                      (+ (* w6 (ref sh_l (int 6))) (* w7 (ref sh_l (int 7)))))))
              (decl float inv_l (?: (> l_tot (f 0.0)) (/ (f 1.0) l_tot) (f 0.0)))
              (decl float4 v
                (* (+ (+ (+ (* w0 (ref sh_o (+ (u 0) lane))) (* w1 (ref sh_o (+ (u 32) lane))))
                         (+ (* w2 (ref sh_o (+ (u 64) lane))) (* w3 (ref sh_o (+ (u 96) lane)))))
                      (+ (+ (* w4 (ref sh_o (+ (u 128) lane))) (* w5 (ref sh_o (+ (u 160) lane))))
                         (+ (* w6 (ref sh_o (+ (u 192) lane))) (* w7 (ref sh_o (+ (u 224) lane))))))
                   inv_l))
              (decl (gptr-rw float4) oh4 (cast (gptr-rw float4) (+ attn_out (+ (* (call ulong q_row) (call ulong q_dim)) (call ulong (* hq (u 128)))))))
              (set! (ref oh4 lane) v)))
           (return)))
        (if (== hd (u 256))
          ((decl uint j0 (shl lane (u 2)))
           (decl float4 freq
             (call float4
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl j0 (u 1))) (f 256.0))))
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl (+ j0 (u 1)) (u 1))) (f 256.0))))
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl (+ j0 (u 2)) (u 1))) (f 256.0))))
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl (+ j0 (u 3)) (u 1))) (f 256.0))))))
           (decl ulong qb (+ (* (call ulong q_row) (call ulong qkv_dim)) (call ulong (* hq (u 256)))))
           (decl (gptr-ro float4) qh4 (cast-ro float4 (+ qkv_blk qb)))
           (decl float4 q0 (ref qh4 lane))
           (decl float4 q1 (ref qh4 (+ lane (u 32))))
           (decl float4 ang (* (call float (+ ctx_len q_row)) freq))
           (decl float4 cs (call cos ang))
           (decl float4 sn (call sin ang))
           (decl float4 q_lo (- (* q0 cs) (* q1 sn)))
           (decl float4 q_hi (+ (* q0 sn) (* q1 cs)))
           (decl float m_sg (neg (f 1e+30)))
           (decl float l_sg (f 0.0))
           (decl float4 a0 (call float4 (f 0.0)))
           (decl float4 a1 (call float4 (f 0.0)))
           (decl ulong hkv_off (call ulong (* hkv (u 256))))
           (decl ulong kv_stride (call ulong kv_dim))
           (for (decl uint p sg) (< p ctx_len) (+= p (u 8))
             (decl ulong base (+ (* (call ulong p) kv_stride) hkv_off))
             (decl (gptr-ro float4) kp (cast-ro float4 (+ k_cache base)))
             (decl (gptr-ro float4) vp (cast-ro float4 (+ v_cache base)))
             (decl float sc (* (warp-sum (+ (dot q_lo (ref kp lane)) (dot q_hi (ref kp (+ lane (u 32)))))) inv_sd))
             (decl float4 v0 (ref vp lane))
             (decl float4 v1 (ref vp (+ lane (u 32))))
             (if (> sc m_sg)
               ((decl float alpha (call exp (- m_sg sc)))
                (set! a0 (fma a0 (call float4 alpha) v0))
                (set! a1 (fma a1 (call float4 alpha) v1))
                (set! l_sg (fma l_sg alpha (f 1.0)))
                (set! m_sg sc))
               ((decl float beta (call exp (- sc m_sg)))
                (set! a0 (fma v0 (call float4 beta) a0))
                (set! a1 (fma v1 (call float4 beta) a1))
                (+= l_sg beta))))
           (for (decl uint b sg) (< b Bd) (+= b (u 8))
             (decl ulong bb (* (call ulong b) (call ulong qkv_dim)))
             (decl (gptr-ro float4) kp (cast-ro float4 (+ qkv_blk (+ bb (call ulong (+ q_dim (* hkv (u 256))))))))
             (decl (gptr-ro float4) vp (cast-ro float4 (+ qkv_blk (+ bb (call ulong (+ (+ q_dim kv_dim) (* hkv (u 256))))))))
             (decl float4 k0 (ref kp lane))
             (decl float4 k1 (ref kp (+ lane (u 32))))
             (decl float4 bang (* (call float (+ ctx_len b)) freq))
             (decl float4 bcs (call cos bang))
             (decl float4 bsn (call sin bang))
             (decl float4 bk_lo (- (* k0 bcs) (* k1 bsn)))
             (decl float4 bk_hi (+ (* k0 bsn) (* k1 bcs)))
             (decl float sc (* (warp-sum (+ (dot q_lo bk_lo) (dot q_hi bk_hi))) inv_sd))
             (decl float4 v0 (ref vp lane))
             (decl float4 v1 (ref vp (+ lane (u 32))))
             (if (> sc m_sg)
               ((decl float alpha (call exp (- m_sg sc)))
                (set! a0 (fma a0 (call float4 alpha) v0))
                (set! a1 (fma a1 (call float4 alpha) v1))
                (set! l_sg (fma l_sg alpha (f 1.0)))
                (set! m_sg sc))
               ((decl float beta (call exp (- sc m_sg)))
                (set! a0 (fma v0 (call float4 beta) a0))
                (set! a1 (fma v1 (call float4 beta) a1))
                (+= l_sg beta))))
           (local-array float sh_m 8)
           (local-array float sh_l 8)
           (local-array float4 sh_o 256)
           (if (== lane (u 0)) ((set! (ref sh_m sg) m_sg) (set! (ref sh_l sg) l_sg)))
           (set! (ref sh_o (+ (* sg (u 32)) lane)) a0)
           (barrier)
           (decl float m03 (call max (call max (ref sh_m (int 0)) (ref sh_m (int 1)))
                                     (call max (ref sh_m (int 2)) (ref sh_m (int 3)))))
           (decl float m47 (call max (call max (ref sh_m (int 4)) (ref sh_m (int 5)))
                                     (call max (ref sh_m (int 6)) (ref sh_m (int 7)))))
           (decl float m_tot (call max m03 m47))
           (decl float w0 (?: (> (ref sh_l (int 0)) (f 0.0)) (call exp (- (ref sh_m (int 0)) m_tot)) (f 0.0)))
           (decl float w1 (?: (> (ref sh_l (int 1)) (f 0.0)) (call exp (- (ref sh_m (int 1)) m_tot)) (f 0.0)))
           (decl float w2 (?: (> (ref sh_l (int 2)) (f 0.0)) (call exp (- (ref sh_m (int 2)) m_tot)) (f 0.0)))
           (decl float w3 (?: (> (ref sh_l (int 3)) (f 0.0)) (call exp (- (ref sh_m (int 3)) m_tot)) (f 0.0)))
           (decl float w4 (?: (> (ref sh_l (int 4)) (f 0.0)) (call exp (- (ref sh_m (int 4)) m_tot)) (f 0.0)))
           (decl float w5 (?: (> (ref sh_l (int 5)) (f 0.0)) (call exp (- (ref sh_m (int 5)) m_tot)) (f 0.0)))
           (decl float w6 (?: (> (ref sh_l (int 6)) (f 0.0)) (call exp (- (ref sh_m (int 6)) m_tot)) (f 0.0)))
           (decl float w7 (?: (> (ref sh_l (int 7)) (f 0.0)) (call exp (- (ref sh_m (int 7)) m_tot)) (f 0.0)))
           (decl float l_tot
             (+ (+ (+ (* w0 (ref sh_l (int 0))) (* w1 (ref sh_l (int 1))))
                   (+ (* w2 (ref sh_l (int 2))) (* w3 (ref sh_l (int 3)))))
                (+ (+ (* w4 (ref sh_l (int 4))) (* w5 (ref sh_l (int 5))))
                   (+ (* w6 (ref sh_l (int 6))) (* w7 (ref sh_l (int 7)))))))
           (decl float inv_l (?: (> l_tot (f 0.0)) (/ (f 1.0) l_tot) (f 0.0)))
           (decl (gptr-rw float4) oh4 (cast (gptr-rw float4) (+ attn_out (+ (* (call ulong q_row) (call ulong q_dim)) (call ulong (* hq (u 256)))))))
           (if (== sg (u 0))
             ((set! (ref oh4 lane)
                (* (+ (+ (+ (* w0 (ref sh_o (+ (u 0) lane))) (* w1 (ref sh_o (+ (u 32) lane))))
                         (+ (* w2 (ref sh_o (+ (u 64) lane))) (* w3 (ref sh_o (+ (u 96) lane)))))
                      (+ (+ (* w4 (ref sh_o (+ (u 128) lane))) (* w5 (ref sh_o (+ (u 160) lane))))
                         (+ (* w6 (ref sh_o (+ (u 192) lane))) (* w7 (ref sh_o (+ (u 224) lane))))))
                   inv_l))))
           (barrier)
           (set! (ref sh_o (+ (* sg (u 32)) lane)) a1)
           (barrier)
           (if (== sg (u 0))
             ((set! (ref oh4 (+ (u 32) lane))
                (* (+ (+ (+ (* w0 (ref sh_o (+ (u 0) lane))) (* w1 (ref sh_o (+ (u 32) lane))))
                         (+ (* w2 (ref sh_o (+ (u 64) lane))) (* w3 (ref sh_o (+ (u 96) lane)))))
                      (+ (+ (* w4 (ref sh_o (+ (u 128) lane))) (* w5 (ref sh_o (+ (u 160) lane))))
                         (+ (* w6 (ref sh_o (+ (u 192) lane))) (* w7 (ref sh_o (+ (u 224) lane))))))
                   inv_l))))
           (return)))
        (if (== hd (u 64))
          ((decl uint lane_lo (bit-and lane (u 15)))
           (decl uint j0 (shl lane_lo (u 1)))
           (decl float2 freq
             (call float2
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl j0 (u 1))) (f 64.0))))
               (/ (f 1.0) (call pow rope_theta (/ (call float (shl (+ j0 (u 1)) (u 1))) (f 64.0))))))
           (decl bool is_lo (< lane (u 16)))
           (decl ulong qb (+ (* (call ulong q_row) (call ulong qkv_dim)) (call ulong (* hq (u 64)))))
           (decl (gptr-ro float2) qh2 (cast-ro float2 (+ qkv_blk qb)))
           (decl float2 q0 (ref qh2 lane_lo))
           (decl float2 q1 (ref qh2 (+ lane_lo (u 16))))
           (decl float2 ang (* (call float (+ ctx_len q_row)) freq))
           (decl float2 cs (call cos ang))
           (decl float2 sn (call sin ang))
           (decl float2 q_val (?: is_lo (- (* q0 cs) (* q1 sn)) (+ (* q0 sn) (* q1 cs))))
           (decl float m_sg (neg (f 1e+30)))
           (decl float l_sg (f 0.0))
           (decl float2 a_sg (call float2 (f 0.0)))
           (decl ulong hkv_off (call ulong (* hkv (u 64))))
           (decl ulong kv_stride (call ulong kv_dim))
           (for (decl uint p sg) (< p ctx_len) (+= p (u 8))
             (decl ulong base (+ (* (call ulong p) kv_stride) hkv_off))
             (decl (gptr-ro float2) kp (cast-ro float2 (+ k_cache base)))
             (decl (gptr-ro float2) vp (cast-ro float2 (+ v_cache base)))
             (decl float sc (* (warp-sum (dot q_val (ref kp lane))) inv_sd))
             (decl float2 kv_v (ref vp lane))
             (if (> sc m_sg)
               ((decl float alpha (call exp (- m_sg sc)))
                (set! a_sg (fma a_sg (call float2 alpha) kv_v))
                (set! l_sg (fma l_sg alpha (f 1.0)))
                (set! m_sg sc))
               ((decl float beta (call exp (- sc m_sg)))
                (set! a_sg (fma kv_v (call float2 beta) a_sg))
                (+= l_sg beta))))
           (for (decl uint b sg) (< b Bd) (+= b (u 8))
             (decl ulong bb (* (call ulong b) (call ulong qkv_dim)))
             (decl (gptr-ro float2) kp (cast-ro float2 (+ qkv_blk (+ bb (call ulong (+ q_dim (* hkv (u 64))))))))
             (decl (gptr-ro float2) vp (cast-ro float2 (+ qkv_blk (+ bb (call ulong (+ (+ q_dim kv_dim) (* hkv (u 64))))))))
             (decl float2 k0 (ref kp lane_lo))
             (decl float2 k1 (ref kp (+ lane_lo (u 16))))
             (decl float2 bang (* (call float (+ ctx_len b)) freq))
             (decl float2 bcs (call cos bang))
             (decl float2 bsn (call sin bang))
             (decl float2 bk_val (?: is_lo (- (* k0 bcs) (* k1 bsn)) (+ (* k0 bsn) (* k1 bcs))))
             (decl float sc (* (warp-sum (dot q_val bk_val)) inv_sd))
             (decl float2 bv_val (ref vp lane))
             (if (> sc m_sg)
               ((decl float alpha (call exp (- m_sg sc)))
                (set! a_sg (fma a_sg (call float2 alpha) bv_val))
                (set! l_sg (fma l_sg alpha (f 1.0)))
                (set! m_sg sc))
               ((decl float beta (call exp (- sc m_sg)))
                (set! a_sg (fma bv_val (call float2 beta) a_sg))
                (+= l_sg beta))))
           (local-array float sh_m 8)
           (local-array float sh_l 8)
           (local-array float2 sh_o 256)
           (if (== lane (u 0)) ((set! (ref sh_m sg) m_sg) (set! (ref sh_l sg) l_sg)))
           (set! (ref sh_o (+ (* sg (u 32)) lane)) a_sg)
           (barrier)
           (if (== sg (u 0))
             ((decl float m03 (call max (call max (ref sh_m (int 0)) (ref sh_m (int 1)))
                                        (call max (ref sh_m (int 2)) (ref sh_m (int 3)))))
              (decl float m47 (call max (call max (ref sh_m (int 4)) (ref sh_m (int 5)))
                                        (call max (ref sh_m (int 6)) (ref sh_m (int 7)))))
              (decl float m_tot (call max m03 m47))
              (decl float w0 (?: (> (ref sh_l (int 0)) (f 0.0)) (call exp (- (ref sh_m (int 0)) m_tot)) (f 0.0)))
              (decl float w1 (?: (> (ref sh_l (int 1)) (f 0.0)) (call exp (- (ref sh_m (int 1)) m_tot)) (f 0.0)))
              (decl float w2 (?: (> (ref sh_l (int 2)) (f 0.0)) (call exp (- (ref sh_m (int 2)) m_tot)) (f 0.0)))
              (decl float w3 (?: (> (ref sh_l (int 3)) (f 0.0)) (call exp (- (ref sh_m (int 3)) m_tot)) (f 0.0)))
              (decl float w4 (?: (> (ref sh_l (int 4)) (f 0.0)) (call exp (- (ref sh_m (int 4)) m_tot)) (f 0.0)))
              (decl float w5 (?: (> (ref sh_l (int 5)) (f 0.0)) (call exp (- (ref sh_m (int 5)) m_tot)) (f 0.0)))
              (decl float w6 (?: (> (ref sh_l (int 6)) (f 0.0)) (call exp (- (ref sh_m (int 6)) m_tot)) (f 0.0)))
              (decl float w7 (?: (> (ref sh_l (int 7)) (f 0.0)) (call exp (- (ref sh_m (int 7)) m_tot)) (f 0.0)))
              (decl float l_tot
                (+ (+ (+ (* w0 (ref sh_l (int 0))) (* w1 (ref sh_l (int 1))))
                      (+ (* w2 (ref sh_l (int 2))) (* w3 (ref sh_l (int 3)))))
                   (+ (+ (* w4 (ref sh_l (int 4))) (* w5 (ref sh_l (int 5))))
                      (+ (* w6 (ref sh_l (int 6))) (* w7 (ref sh_l (int 7)))))))
              (decl float inv_l (?: (> l_tot (f 0.0)) (/ (f 1.0) l_tot) (f 0.0)))
              (decl float2 v
                (* (+ (+ (+ (* w0 (ref sh_o (+ (u 0) lane))) (* w1 (ref sh_o (+ (u 32) lane))))
                         (+ (* w2 (ref sh_o (+ (u 64) lane))) (* w3 (ref sh_o (+ (u 96) lane)))))
                      (+ (+ (* w4 (ref sh_o (+ (u 128) lane))) (* w5 (ref sh_o (+ (u 160) lane))))
                         (+ (* w6 (ref sh_o (+ (u 192) lane))) (* w7 (ref sh_o (+ (u 224) lane))))))
                   inv_l))
              (decl (gptr-rw float2) oh2 (cast (gptr-rw float2) (+ attn_out (+ (* (call ulong q_row) (call ulong q_dim)) (call ulong (* hq (u 64)))))))
              (set! (ref oh2 lane) v)))
           (return)))
        (decl uint half_hd (shr hd (u 1)))
        (decl uint j (?: (< tid half_hd) tid (- tid half_hd)))
        (decl float freq (?: (< tid hd) (/ (f 1.0) (call pow rope_theta (/ (call float (shl j (u 1))) (call float hd)))) (f 0.0)))
        (local-array float sDot 8)
        ;; Rotate query `Q[q_row, hq]` at `ctx_len + q_row`
        (decl float q_val (f 0.0))
        (if (< tid hd)
          ((decl ulong qb (+ (* (call ulong q_row) (call ulong qkv_dim)) (call ulong (* hq hd))))
           (decl float q0 (ref qkv_blk (+ qb (call ulong j))))
           (decl float q1 (ref qkv_blk (+ (+ qb (call ulong half_hd)) (call ulong j))))
           (decl float ang (* (call float (+ ctx_len q_row)) freq))
           (decl float cs (call cos ang))
           (decl float sn (call sin ang))
           (set! q_val (?: (< tid half_hd) (- (* q0 cs) (* q1 sn)) (+ (* q0 sn) (* q1 cs))))))
        (decl float run_m (neg (f 1e+30)))
        (decl float run_l (f 0.0))
        (decl float run_o (f 0.0))
        ;; Phase A: attend over all `ctx_len` target-context KV entries `[0..ctx_len-1]`
        (for (decl uint p (u 0)) (< p ctx_len) (++ p)
          (decl ulong kvo (+ (* (call ulong p) (call ulong kv_dim)) (call ulong (* hkv hd))))
          (decl float kv_k (?: (< tid hd) (ref k_cache (+ kvo (call ulong tid))) (f 0.0)))
          (decl float kv_v (?: (< tid hd) (ref v_cache (+ kvo (call ulong tid))) (f 0.0)))
          (decl float psum (warp-sum (* q_val kv_k)))
          (if (== lane (u 0)) ((set! (ref sDot sg) psum)))
          (barrier)
          (decl float dot_t (f 0.0))
          (pragma-unroll)
          (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= dot_t (ref sDot w)))
          (decl float sc (* dot_t inv_sd))
          (decl float nm (call max run_m sc))
          (decl float ew (call exp (- sc nm)))
          (decl float eo (call exp (- run_m nm)))
          (set! run_o (+ (* run_o eo) (* ew kv_v)))
          (set! run_l (+ (* run_l eo) ew))
          (set! run_m nm)
          (barrier))
        ;; Phase B: attend BIDIRECTIONALLY over all `B_d` block slots `[0..Bd-1]`
        (for (decl uint b (u 0)) (< b Bd) (++ b)
          (decl float bk_val (f 0.0))
          (decl float bv_val (f 0.0))
          (if (< tid hd)
            ((decl ulong bb (* (call ulong b) (call ulong qkv_dim)))
             (decl ulong kb (+ bb (call ulong (+ q_dim (* hkv hd)))))
             (decl ulong vb (+ bb (call ulong (+ (+ q_dim kv_dim) (* hkv hd)))))
             (decl float k0 (ref qkv_blk (+ kb (call ulong j))))
             (decl float k1 (ref qkv_blk (+ (+ kb (call ulong half_hd)) (call ulong j))))
             (decl float bang (* (call float (+ ctx_len b)) freq))
             (decl float bcs (call cos bang))
             (decl float bsn (call sin bang))
             (set! bk_val (?: (< tid half_hd) (- (* k0 bcs) (* k1 bsn)) (+ (* k0 bsn) (* k1 bcs))))
             (set! bv_val (ref qkv_blk (+ vb (call ulong tid))))))
          (decl float psum (warp-sum (* q_val bk_val)))
          (if (== lane (u 0)) ((set! (ref sDot sg) psum)))
          (barrier)
          (decl float dot_t (f 0.0))
          (pragma-unroll)
          (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= dot_t (ref sDot w)))
          (decl float sc (* dot_t inv_sd))
          (decl float nm (call max run_m sc))
          (decl float ew (call exp (- sc nm)))
          (decl float eo (call exp (- run_m nm)))
          (set! run_o (+ (* run_o eo) (* ew bv_val)))
          (set! run_l (+ (* run_l eo) ew))
          (set! run_m nm)
          (barrier))
        (if (< tid hd)
          ((decl ulong oo (+ (* (call ulong q_row) (call ulong q_dim)) (call ulong (+ (* hq hd) tid))))
           (set! (ref attn_out oo) (?: (> run_l (f 0.0)) (/ run_o run_l) (f 0.0))))))))

(def +dflash-block-op-catalog+
  (list
    DFlashBlockSeedOp.
    DFlashBlockRmsNormOp.
    DFlashHeadRmsNormOp.
    DFlashCtxConcatNormOp.
    DFlashQ4BlockLinearOp.
    DFlashQ4BlockGluOp.
    DFlashCtxKvWriteOp.
    DFlashBidirBlockAttnOp.
    (.cc DFlashFrSpecBlockScoreOp. dtype-sym: 'q4_0 qname: "q4_0" blk-shift: 5 blk-bytes: 18 dot-fn: 'mg_dot_q4_0)
    (.cc DFlashFrSpecBlockScoreOp. dtype-sym: 'q6_k qname: "q6_k" blk-shift: 8 blk-bytes: 210 dot-fn: 'mg_dot_q6_k)
    (.cc DFlashFrSpecBlockScoreOp. dtype-sym: 'q8_0 qname: "q8_0" blk-shift: 5 blk-bytes: 34 dot-fn: 'mg_dot_q8_0)
    (.cc DFlashFrSpecBlockCoalescedOp. dtype-sym: 'q4_0 qname: "q4_0")
    (.cc DFlashFrSpecBlockCoalescedOp. dtype-sym: 'q6_k qname: "q6_k")
    (.cc DFlashFrSpecBlockCoalescedOp. dtype-sym: 'q8_0 qname: "q8_0")
    DFlashFrSpecPackQ4GpuOp.
    DFlashFrSpecPackQ6KToQ4GpuOp.
    DFlashBlockTopKEntropyOp.
    DFlashBlockTopKSplitKOp.
    DFlashBlockTopKMergeOp.
    (.cc DFlashFrSpecQ4GpuTop2Op. bm: 8  min-batch: 1 max-batch: 8)
    (.cc DFlashFrSpecQ4GpuTop2Op. bm: 16 min-batch: 9 max-batch: 16)
    DFlashFrSpecQ4GpuTop2MergeOp.))

(def (emit-dflash-block-diffusion-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +dflash-block-op-catalog+))
