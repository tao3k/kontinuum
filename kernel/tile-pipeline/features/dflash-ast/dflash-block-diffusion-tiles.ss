;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Single-Pass Parallel Block-Diffusion (`DFlash`) Speculative
;;; Drafter Micro-Kernels (`kernel/tile-pipeline/features/graph-ast/dflash-block-diffusion-tiles.ss`).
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
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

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
  +dflash-block-op-catalog+
  emit-dflash-block-diffusion-tiles-ast)

(def (%df-sym . parts)
  (string->symbol
    (apply string-append
           (map (lambda (p) (if (number? p) (number->string p) (if (symbol? p) (symbol->string p) p)))
                parts))))

(def (%df-iota n)
  (let lp ((i 0) (acc '()))
    (if (fx= i n) (reverse acc) (lp (fx+ i 1) (cons i acc)))))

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
        (decl ulong dst_off (* (call ulong r) (call ulong H)))
        (decl ulong m_off (?: (== r (u 0)) (ul 0) (* (call ulong (- r (u 1))) (call ulong mask_stride))))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v (?: (== r (u 0)) (ref anchor_emb i) (ref mask_emb (+ m_off (call ulong i)))))
          (set! (ref blk_out (+ dst_off (call ulong i))) v)))))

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
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v (?: (!= has_res (u 0))
                            (+ (ref res_io (+ off (call ulong i))) (ref x_in (+ off (call ulong i))))
                            (ref x_in (+ off (call ulong i)))))
          (if (!= has_res (u 0)) ((set! (ref res_io (+ off (call ulong i))) v)))
          (+= a0 (* v v)))
        (set! a0 (warp-sum a0))
        (if (== lane (u 0)) ((set! (ref s0 sg) a0)))
        (barrier)
        (if (== tid (u 0))
          ((decl float t0 (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= t0 (ref s0 w)))
           (set! (ref s0 (int 0)) (call rsqrt (+ (/ t0 (call float H)) eps)))))
        (barrier)
        (decl float r0 (ref s0 (int 0)))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float sv (?: (!= has_res (u 0))
                             (ref res_io (+ off (call ulong i)))
                             (ref x_in (+ off (call ulong i)))))
          (set! (ref y_out (+ off (call ulong i))) (* (* sv r0) (ref w_norm i)))))))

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
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v0 (ref tap_lo (+ src_off (call ulong i))))
          (decl float v1 (ref tap_mid (+ src_off (call ulong i))))
          (decl float v2 (ref tap_hi (+ src_off (call ulong i))))
          (+= a0 (* v0 v0)) (+= a1 (* v1 v1)) (+= a2 (* v2 v2)))
        (set! a0 (warp-sum a0)) (set! a1 (warp-sum a1)) (set! a2 (warp-sum a2))
        (if (== lane (u 0))
          ((set! (ref s0 sg) a0) (set! (ref s1 sg) a1) (set! (ref s2 sg) a2)))
        (barrier)
        (if (== tid (u 0))
          ((decl float t0 (f 0.0)) (decl float t1 (f 0.0)) (decl float t2 (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w)
             (+= t0 (ref s0 w)) (+= t1 (ref s1 w)) (+= t2 (ref s2 w)))
           (set! (ref s0 (int 0)) (call rsqrt (+ (/ t0 (call float H)) eps)))
           (set! (ref s1 (int 0)) (call rsqrt (+ (/ t1 (call float H)) eps)))
           (set! (ref s2 (int 0)) (call rsqrt (+ (/ t2 (call float H)) eps)))))
        (barrier)
        (decl float r0 (ref s0 (int 0)))
        (decl float r1 (ref s1 (int 0)))
        (decl float r2 (ref s2 (int 0)))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (set! (ref out_3h (+ dst_off (call ulong i))) (* (ref tap_lo (+ src_off (call ulong i))) r0))
          (set! (ref out_3h (+ dst_off (call ulong (+ H i)))) (* (ref tap_mid (+ src_off (call ulong i))) r1))
          (set! (ref out_3h (+ dst_off (call ulong (+ (* (u 2) H) i)))) (* (ref tap_hi (+ src_off (call ulong i))) r2))))))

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

;; 4. Parallel `B_d`-Row Fused `Q4_0` SwiGLU (`mg_dflash_q4_glu_b`):
;;    `gx = ceil(N / 4)`, `gy = B_d`, `bx = 128`.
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
        (decl ulong rb (* (call ulong (shr K (int 5))) (ul 18)))
        (decl (gptr-ro uchar) wgr (+ Wg_q4 (* (call ulong col) rb)))
        (decl (gptr-ro uchar) wur (+ Wu_q4 (* (call ulong col) rb)))
        (decl (gptr-ro float) xrow (+ X (* (call ulong r) (call ulong K))))
        (decl float gv (call mg_dot_q4_0 wgr xrow K lane))
        (decl float uv (call mg_dot_q4_0 wur xrow K lane))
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
        (if (or (>= r n_rows) (>= pos max_ctx) (>= tid hd)) ((return)))
        (decl uint half_hd (shr hd (u 1)))
        (decl uint j (?: (< tid half_hd) tid (- tid half_hd)))
        (decl float freq (/ (f 1.0) (call pow rope_theta (/ (call float (shl j (u 1))) (call float hd)))))
        (decl float ang (* (call float pos) freq))
        (decl float cs (call cos ang))
        (decl float sn (call sin ang))
        (decl ulong row_base (* (call ulong r) (call ulong (shl kv_dim (u 1)))))
        (decl ulong k_base (+ row_base (call ulong (* hkv hd))))
        (decl ulong v_base (+ (+ row_base (call ulong kv_dim)) (call ulong (* hkv hd))))
        (decl float k0 (ref kv_in (+ k_base (call ulong j))))
        (decl float k1 (ref kv_in (+ (+ k_base (call ulong half_hd)) (call ulong j))))
        (decl float k_rot (?: (< tid half_hd) (- (* k0 cs) (* k1 sn)) (+ (* k0 sn) (* k1 cs))))
        (decl ulong dst_off (+ (* (call ulong pos) (call ulong kv_dim)) (call ulong (+ (* hkv hd) tid))))
        (set! (ref k_cache dst_off) k_rot)
        (set! (ref v_cache dst_off) (ref kv_in (+ v_base (call ulong tid)))))))

;; 6. Bidirectional Block + Target-Context GQA Attention (`mg_dflash_bidir_attn_b`):
;;    `gx = n_q`, `gy = B_d`, `bx = 256` (`hd <= 256`, Lean Theorem 34, `ctx_len + B_d <= max_ctx`).
;;    Row `q_row` attends over ALL `ctx_len` context KV slots `[0..ctx_len-1]` AND
;;    ALL `B_d` block slots `[0..B_d-1]` BIDIRECTIONALLY (no causal mask inside block!).
(.def (DFlashBidirBlockAttnOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-bidirectional-block-gqa-attn
  op-kind: 'dflash-attn dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 4 max-batch: 16
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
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
        (decl uint half_hd (shr hd (u 1)))
        (decl uint j (?: (< tid half_hd) tid (- tid half_hd)))
        (decl float freq (?: (< tid hd) (/ (f 1.0) (call pow rope_theta (/ (call float (shl j (u 1))) (call float hd)))) (f 0.0)))
        (decl float inv_sd (/ (f 1.0) (call sqrt (call float hd))))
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

;; 7. Parallel `B_d`-Row Zero-Copy `FR-Spec` Target LM-Head Scoring:
;;    `gx = ceil(K_fr / 4)`, `gy = B_d`, `bx = 128` -> `out_logits[r * K_fr + s]`.
(.def (DFlashFrSpecBlockScoreOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-parallel-frspec-lmhead
  op-kind: 'dflash-frspec dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_dflash_frspec"
  blk-shift: 5 blk-bytes: 18 dot-fn: 'mg_dot_q4_0
  bm: 16 bn: 4 bk: 256 bank-pad: 0 warps: 4 min-batch: 4 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_dflash_frspec_" (.@ self qname) "_b")
  .emit-ast:
    (lambda (L)
      (let ((nm  (string->symbol (.@ self pso-name)))
            (sh  (.@ self blk-shift))
            (bb  (.@ self blk-bytes))
            (dfn (.@ self dot-fn)))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_lm 0) (ro float X 1) (ro uint frspec_ids 2) (rw float out_logits 3)
           (const uint K_fr 4) (const uint H 5) (const uint Bd 6) (const float softcap 7))
          (decl uint s (+ (shl (gid-x) (int 2)) sg))
          (decl uint r (gid-y))
          (if (or (>= s K_fr) (>= r Bd)) ((return)))
          (decl uint tok (ref frspec_ids s))
          (decl ulong rb (* (call ulong (shr H (int ,sh))) (ul ,bb)))
          (decl (gptr-ro uchar) wrow (+ W_lm (* (call ulong tok) rb)))
          (decl (gptr-ro float) xrow (+ X (* (call ulong r) (call ulong H))))
          (decl float lv (call ,dfn wrow xrow H lane))
          (if (== lane (u 0))
            ((decl float rv (?: (> softcap (f 0.0))
                                (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0))))
                                lv))
             (set! (ref out_logits (+ (* (call ulong r) (call ulong K_fr)) (call ulong s))) rv)))))))

;; 7b. Single-Weight-Read `sA`-Staged `256t` Coalesced `B_d`-Row Zero-Copy `FR-Spec` Scoring
;;     (`mg_dflash_frspec_blk_{q4_0,q6_k,q8_0}_b`, Lean Theorem 34):
;;     `gx = ceil(K_fr / 8)`, `gy = 1`, `bx = 256` (`8` warps = `8` vocab rows share ONE
;;     `sA[16][32]` SRAM load per 32-col chunk -> `8x` fewer `X` loads + `B_d`x fewer weight reads!).
(.def (DFlashFrSpecBlockCoalescedOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-coalesced-sa-staged-frspec-lmhead
  op-kind: 'dflash-frspec dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_dflash_frspec_blk"
  bm: 16 bn: 8 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 16
  sram-bytes: 2048 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_dflash_frspec_blk_" (.@ self qname) "_b")
  .emit-ast:
    (lambda (L)
      (let ((nm (string->symbol (.@ self pso-name)))
            (dt (.@ self dtype-sym))
            (rs (%df-iota 16)))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_lm 0) (ro float X 1) (ro uint frspec_ids 2) (rw float out_logits 3)
           (const uint K_fr 4) (const uint H 5) (const uint Bd 6) (const float softcap 7))
          (decl uint s (+ (shl (gid-x) (int 3)) sg))
          (decl uint valid_s (?: (< s K_fr) (u 1) (u 0)))
          (decl uint tok (?: (!= valid_s (u 0)) (ref frspec_ids s) (u 0)))
          (for-unroll (r rs)
            (decl float ,(%df-sym "a" r) (f 0.0)))
          (if-compile (eq? dt 'q4_0)
            ((local-array float sA 512)
             (decl uint nb (shr H (int 5)))
             (decl ulong rb (* (call ulong nb) (ul 18)))
             (decl (gptr-ro uchar) wrow (+ W_lm (* (call ulong tok) rb)))
             (decl uint l16 (bit-and lane (u 15)))
             (decl uint hi  (shr lane (int 4)))
             (for (decl uint b (u 0)) (< b nb) (++ b)
               (decl uint k0 (shl b (int 5)))
               (for (decl uint i tid) (< i (* Bd (u 32))) (+= i (u 256))
                 (decl uint rr (shr i (int 5)))
                 (decl uint cc (bit-and i (u 31)))
                 (set! (ref sA i) (ref X (+ (* (call ulong rr) (call ulong H)) (call ulong (+ k0 cc))))))
               (barrier)
               (if (!= valid_s (u 0))
                 ((decl (gptr-ro uchar) bp (+ wrow (* (call ulong b) (ul 18))))
                  (decl float d (ld-f16 bp))
                  (decl uint qb (call uint (ref bp (+ (u 2) l16))))
                  (decl uint qn (?: (== hi (u 0)) (bit-and qb (u 15)) (shr qb (u 4))))
                  (decl float w (* (call float (- (call int qn) (int 8))) d))
                  (for-unroll (r rs)
                    (if (< (u ,r) Bd)
                      ((+= ,(%df-sym "a" r) (* w (ref sA (+ (shl (u ,r) (int 5)) lane)))))))))
               (barrier)))
            ((if-compile (eq? dt 'q8_0)
               ((local-array float sA 512)
                (decl uint nb (shr H (int 5)))
                (decl ulong rb (* (call ulong nb) (ul 34)))
                (decl (gptr-ro uchar) wrow (+ W_lm (* (call ulong tok) rb)))
                (for (decl uint b (u 0)) (< b nb) (++ b)
                  (decl uint k0 (shl b (int 5)))
                  (for (decl uint i tid) (< i (* Bd (u 32))) (+= i (u 256))
                    (decl uint rr (shr i (int 5)))
                    (decl uint cc (bit-and i (u 31)))
                    (set! (ref sA i) (ref X (+ (* (call ulong rr) (call ulong H)) (call ulong (+ k0 cc))))))
                  (barrier)
                  (if (!= valid_s (u 0))
                    ((decl (gptr-ro uchar) bp (+ wrow (* (call ulong b) (ul 34))))
                     (decl float d (ld-f16 bp))
                     (decl float w (* (call float (ref (cast-ro char (+ bp (u 2))) lane)) d))
                     (for-unroll (r rs)
                       (if (< (u ,r) Bd)
                         ((+= ,(%df-sym "a" r) (* w (ref sA (+ (shl (u ,r) (int 5)) lane)))))))))
                  (barrier)))
               ((decl uint nb (shr H (int 8)))
                (decl ulong rb (* (call ulong nb) (ul 210)))
                (decl (gptr-ro uchar) wrow (+ W_lm (* (call ulong tok) rb)))
                (decl uint hi_i (shr lane (int 4)))
                (decl uint l16  (bit-and lane (u 15)))
                (decl uint off  (* l16 (u 2)))
                (decl uint is   (shr l16 (int 3)))
                (if (!= valid_s (u 0))
                  ((for (decl uint sb (u 0)) (< sb nb) (++ sb)
                     (decl (gptr-ro uchar) p (+ wrow (* (call ulong sb) (ul 210))))
                     (decl uint xb (+ (* sb (u 256)) (+ (* hi_i (u 128)) off)))
                     (decl float d (ld-f16 (+ p (u 208))))
                     (decl (gptr-ro uchar) ql (+ (+ p (* hi_i (u 64))) off))
                     (decl (gptr-ro uchar) qh (+ (+ (+ p (u 128)) (* hi_i (u 32))) off))
                     (decl (gptr-ro char) scp (cast-ro char (+ (+ (+ p (u 192)) (* hi_i (u 8))) is)))
                     (decl ushort ql0 (ld-ro ushort ql))
                     (decl ushort ql1 (ld-ro ushort (+ ql (u 32))))
                     (decl ushort qhb (ld-ro ushort qh))
                     (decl float s0 (* d (call float (ref scp (int 0)))))
                     (decl float s2 (* d (call float (ref scp (int 2)))))
                     (decl float s4 (* d (call float (ref scp (int 4)))))
                     (decl float s6 (* d (call float (ref scp (int 6)))))
                     (decl float2 w0 (* s0 (call float2
                                             (call float (- (call int (bit-or (bit-and ql0 (u 15)) (shl (bit-and qhb (u 3)) (u 4)))) (int 32)))
                                             (call float (- (call int (bit-or (bit-and (shr ql0 (u 8)) (u 15)) (shl (bit-and (shr qhb (u 8)) (u 3)) (u 4)))) (int 32))))))
                     (decl float2 w1 (* s2 (call float2
                                             (call float (- (call int (bit-or (bit-and ql1 (u 15)) (shl (bit-and (shr qhb (u 2)) (u 3)) (u 4)))) (int 32)))
                                             (call float (- (call int (bit-or (bit-and (shr ql1 (u 8)) (u 15)) (shl (bit-and (shr qhb (u 10)) (u 3)) (u 4)))) (int 32))))))
                     (decl float2 w2 (* s4 (call float2
                                             (call float (- (call int (bit-or (bit-and (shr ql0 (u 4)) (u 15)) (shl (bit-and (shr qhb (u 4)) (u 3)) (u 4)))) (int 32)))
                                             (call float (- (call int (bit-or (bit-and (shr ql0 (u 12)) (u 15)) (shl (bit-and (shr qhb (u 12)) (u 3)) (u 4)))) (int 32))))))
                     (decl float2 w3 (* s6 (call float2
                                             (call float (- (call int (bit-or (bit-and (shr ql1 (u 4)) (u 15)) (shl (bit-and (shr qhb (u 6)) (u 3)) (u 4)))) (int 32)))
                                             (call float (- (call int (bit-or (bit-and (shr ql1 (u 12)) (u 15)) (shl (bit-and (shr qhb (u 14)) (u 3)) (u 4)))) (int 32))))))
                     (for-unroll (r rs)
                       (if (< (u ,r) Bd)
                         ((decl (gptr-ro float) xr (+ X (+ (* (call ulong (u ,r)) (call ulong H)) (call ulong xb))))
                          (+= ,(%df-sym "a" r)
                              (+ (+ (dot w0 (ld-ro float2 xr)) (dot w1 (ld-ro float2 (+ xr (u 32)))))
                                 (+ (dot w2 (ld-ro float2 (+ xr (u 64)))) (dot w3 (ld-ro float2 (+ xr (u 96)))))))))))))))))
          (if (!= valid_s (u 0))
            ((for-unroll (r rs)
               (if (< (u ,r) Bd)
                 ((decl float lv (warp-sum ,(%df-sym "a" r)))
                  (if (== lane (u 0))
                    ((decl float rv (?: (> softcap (f 0.0))
                                        (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0))))
                                        lv))
                     (set! (ref out_logits (+ (* (call ulong (u ,r)) (call ulong K_fr)) (call ulong s))) rv))))))))))))

;; 7c. Indexed `FR-Spec` -> K-Major `Q4_0_GPU` Tile Packer (`mg_dflash_pack_frspec_q4gpu`):
;;     Packs `K_fr` indexed `Q4_0` LM-Head rows (`frspec_ids[0..K_fr-1]`) ONCE into
;;     `1,152 B` K-major `Q4_0_GPU` tiles (`11.25 MiB` for `K_fr=8192, H=2560`) so
;;     `DFlash` scores ALL `B_d <= 16` rows in `0.37-0.54 ms` via `mg_qmm_q4gpu_m8/m16`!
(.def (DFlashFrSpecPackQ4GpuOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-frspec-q4gpu-tile-pack
  op-kind: 'pack dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_dflash"
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_pack_frspec_q4gpu"
  .emit-ast:
    (lambda (L)
      (let* ((qsym (lambda (dk dn) (string->symbol (string-append "q" (number->string dk) (number->string dn)))))
             (pack2k (lambda (ka kb)
                       `(bit-or
                          (bit-or (bit-or ,(qsym ka 0) (shl ,(qsym ka 1) (u 16)))
                                  (bit-or (shl ,(qsym ka 2) (u 4)) (shl ,(qsym ka 3) (u 20))))
                          (bit-or (bit-or (shl ,(qsym kb 0) (u 8)) (shl ,(qsym kb 1) (u 24)))
                                  (bit-or (shl ,(qsym kb 2) (u 12)) (shl ,(qsym kb 3) (u 28))))))))
        (tile-kernel-2d-tid L 'mg_dflash_pack_frspec_q4gpu
          ((ro uchar W_lm 0) (ro uint frspec_ids 1) (rw uchar W_gpu 2)
           (const uint K_fr 3) (const uint H 4))
          (decl uint tn (gid-x))
          (decl uint kp (gid-y))
          (decl uint nt32 (shr (+ K_fr (u 31)) (int 5)))
          (decl uint nk64 (shr H (int 6)))
          (if (or (>= tn nt32) (>= kp nk64)) ((return)))
          (decl ulong tidx (+ (* (call ulong tn) (call ulong nk64)) (call ulong kp)))
          (decl uint nc4   (bit-and tid (u 7)))
          (decl uint kg    (shr tid (int 3)))
          (decl uint k_blk (shr tid (int 6)))
          (decl uint hi    (bit-and (shr kg (int 2)) (u 1)))
          (decl uint b_off (+ (u 2) (shl (bit-and kg (u 3)) (int 2))))
          (decl uint blk   (bit-or (shl kp (u 1)) k_blk))
          (decl ulong nblk (shl (call ulong nk64) (u 1)))
          (decl uint write_s (?: (== (bit-and kg (u 7)) (u 0)) (u 1) (u 0)))
          (decl (gptr-rw uchar) tbase (+ W_gpu (* tidx (ul 1152))))
          (decl (gptr-rw uint) wq (cast (gptr-rw uint) tbase))
          (decl (gptr-rw half) ws (cast (gptr-rw half) (+ tbase (ul 1024))))
          (for-unroll (dn '(0 1 2 3))
            (decl uint ,(%df-sym "q0" dn) (u 8))
            (decl uint ,(%df-sym "q1" dn) (u 8))
            (decl uint ,(%df-sym "q2" dn) (u 8))
            (decl uint ,(%df-sym "q3" dn) (u 8))
            (scope
              (decl uint row (+ (+ (* tn (u 32)) (shl nc4 (int 2))) (u ,dn)))
              (decl uint s_idx (+ (+ (shl k_blk (int 5)) (shl nc4 (int 2))) (u ,dn)))
              (if (>= row K_fr)
                ((if (!= write_s (u 0)) ((set! (ref ws s_idx) (f16-lit 0.0)))))
                ((decl uint tok (ref frspec_ids row))
                 (decl (gptr-ro uchar) bp (+ W_lm (* (+ (* (call ulong tok) nblk) (call ulong blk)) (ul 18))))
                 (if (!= write_s (u 0)) ((set! (ref ws s_idx) (ld-f16-raw bp))))
                 (for-unroll (dk '(0 1 2 3))
                   (decl uint ,(%df-sym "by" dk) (call uint (ref bp (+ b_off (u ,dk)))))
                   (set! ,(qsym dk dn) (?: (== hi (u 0)) (bit-and ,(%df-sym "by" dk) (u 15)) (shr ,(%df-sym "by" dk) (u 4)))))))))
          (decl uint q_out (shl tid (u 1)))
          (set! (ref wq q_out) ,(pack2k 0 1))
          (set! (ref wq (+ q_out (u 1))) ,(pack2k 2 3))))))

;; 7d. Indexed `Q6_K` `FR-Spec` -> K-Major `Q4_0_GPU` Tile Packer (`mg_dflash_pack_frspec_q6k_q4gpu`, `DF-7`):
;;     Dequantizes `K_fr` indexed `Q6_K` LM-Head rows (`210 B / 256 cols`) ONCE into exact
;;     `1,152 B` K-major `Q4_0_GPU` MMA tiles (`~25 MiB` for Gemma-4 `K_fr=16384, H=2816`)
;;     so `mg_qmm_q4gpu_m8/m16` scores all `B_d <= 16` rows in `< 1 ms` instead of `~90-140 ms`!
(.def (DFlashFrSpecPackQ6KToQ4GpuOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-frspec-q6k-to-q4gpu-tile-pack
  op-kind: 'pack dtype-sym: 'q6_k qname: "q6_k" pso-prefix: "mg_dflash"
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  sram-bytes: 8448 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_pack_frspec_q6k_q4gpu"
  .emit-ast:
    (lambda (L)
      (let* ((qsym (lambda (dk dn) (string->symbol (string-append "q" (number->string dk) (number->string dn)))))
             (pack2k (lambda (ka kb)
                       `(bit-or
                          (bit-or (bit-or ,(qsym ka 0) (shl ,(qsym ka 1) (u 16)))
                                  (bit-or (shl ,(qsym ka 2) (u 4)) (shl ,(qsym ka 3) (u 20))))
                          (bit-or (bit-or (shl ,(qsym kb 0) (u 8)) (shl ,(qsym kb 1) (u 24)))
                                  (bit-or (shl ,(qsym kb 2) (u 12)) (shl ,(qsym kb 3) (u 28))))))))
        (tile-kernel-2d-tid L 'mg_dflash_pack_frspec_q6k_q4gpu
          ((ro uchar W_lm 0) (ro uint frspec_ids 1) (rw uchar W_gpu 2)
           (const uint K_fr 3) (const uint H 4))
          (decl uint tn (gid-x))
          (decl uint kp (gid-y))
          (decl uint nt32 (shr (+ K_fr (u 31)) (int 5)))
          (decl uint nk64 (shr H (int 6)))
          (if (or (>= tn nt32) (>= kp nk64)) ((return)))
          (decl ulong tidx (+ (* (call ulong tn) (call ulong nk64)) (call ulong kp)))
          (decl (gptr-rw uchar) tbase (+ W_gpu (* tidx (ul 1152))))
          (decl (gptr-rw uint) wq (cast (gptr-rw uint) tbase))
          (decl (gptr-rw half) ws (cast (gptr-rw half) (+ tbase (ul 1024))))
          (local-array float sW 2048)
          (local-array float sInvD 64)
          (decl ulong row_bytes (* (call ulong (shr H (int 8))) (ul 210)))
          ;; Phase 1: Dequantize `32 x 64` Q6_K tile into SRAM `sW[r * 64 + c]`
          (for (decl uint idx tid) (< idx (u 2048)) (+= idx (u 128))
            (decl uint r (shr idx (int 6)))
            (decl uint c (bit-and idx (u 63)))
            (decl uint row (+ (shl tn (int 5)) r))
            (if (>= row K_fr)
              ((set! (ref sW idx) (f 0.0)))
              ((decl uint tok (ref frspec_ids row))
               (decl uint col (+ (shl kp (int 6)) c))
               (decl uint sb (shr col (int 8)))
               (decl uint in_sb (bit-and col (u 255)))
               (decl uint half_i (shr in_sb (int 7)))
               (decl uint in_h (bit-and in_sb (u 127)))
               (decl uint quad (shr in_h (int 5)))
               (decl uint l32 (bit-and in_h (u 31)))
               (decl (gptr-ro uchar) p (+ (+ W_lm (* (call ulong tok) row_bytes)) (* (call ulong sb) (ul 210))))
               (decl float d_sb (ld-f16 (+ p (u 208))))
               (decl uint is_sc (+ (+ (shl half_i (int 3)) (shl quad (int 1))) (shr l32 (int 4))))
               (decl float sc (call float (ref (cast-ro char (+ p (u 192))) is_sc)))
               (decl uint ql_idx (+ (+ (shl half_i (int 6)) (shl (bit-and quad (u 1)) (int 5))) l32))
               (decl uint ql_b (call uint (ref p ql_idx)))
               (decl uint ql_n (?: (< quad (u 2)) (bit-and ql_b (u 15)) (shr ql_b (int 4))))
               (decl uint qh_b (call uint (ref p (+ (+ (u 128) (shl half_i (int 5))) l32))))
               (decl uint qh_n (bit-and (shr qh_b (shl quad (int 1))) (u 3)))
               (decl int q6 (- (call int (bit-or ql_n (shl qh_n (int 4)))) (int 32)))
               (set! (ref sW idx) (* (* d_sb sc) (call float q6))))))
          (barrier)
          ;; Phase 2: Compute 64 Q4_0 block scales (`2` 32-col blocks x `32` rows) & emit `ws`
          (if (< tid (u 64))
            ((decl uint kb (shr tid (int 5)))
             (decl uint r  (bit-and tid (u 31)))
             (decl uint base (+ (shl r (int 6)) (shl kb (int 5))))
             (decl float amax (f 0.0))
             (for (decl uint c (u 0)) (< c (u 32)) (++ c)
               (decl float av (call fabs (ref sW (+ base c))))
               (if (> av amax) ((set! amax av))))
             (decl float d (/ amax (f 7.0)))
             (set! (ref ws tid) (call half d))
             (set! (ref sInvD tid) (?: (> d (f 1e-12)) (/ (f 1.0) d) (f 0.0)))))
          (barrier)
          ;; Phase 3: Quantize & pack K-major `Q4_0_GPU` nibbles (exact `DFlashFrSpecPackQ4GpuOp.` layout)
          (decl uint nc4   (bit-and tid (u 7)))
          (decl uint kg    (shr tid (int 3)))
          (decl uint k_blk (shr tid (int 6)))
          (decl uint col0  (+ (shl k_blk (int 5)) (shl (bit-and kg (u 7)) (int 2))))
          (for-unroll (dn '(0 1 2 3))
            (decl uint ,(%df-sym "q0" dn) (u 8))
            (decl uint ,(%df-sym "q1" dn) (u 8))
            (decl uint ,(%df-sym "q2" dn) (u 8))
            (decl uint ,(%df-sym "q3" dn) (u 8))
            (scope
              (decl uint r (+ (shl nc4 (int 2)) (u ,dn)))
              (decl float invd (ref sInvD (+ (shl k_blk (int 5)) r)))
              (decl uint row_c (+ (shl r (int 6)) col0))
              (for-unroll (dk '(0 1 2 3))
                (set! ,(qsym dk dn)
                      (call uint (call clamp (+ (call rint (* (ref sW (+ row_c (u ,dk))) invd)) (f 8.0))
                                             (f 0.0) (f 15.0)))))))
          (decl uint q_out (shl tid (u 1)))
          (set! (ref wq q_out) ,(pack2k 0 1))
          (set! (ref wq (+ q_out (u 1))) ,(pack2k 2 3))))))

;; 8. Parallel `B_d`-Row Top-2 + Shannon Entropy Reduction (`mg_dflash_block_topk_entropy_b`):
;;    `gx = B_d`, `bx = 256`: writes `out_toks[r*2..r*2+1]` and `out_meta[r*4..r*4+3]`
;;    (`[p0, p1, H_bits, margin]`), `<= 256 B` total host readback!
;;    Supports fused lossless `softcap` (`> 0.0`) so `Q4_0_GPU` MMA logits preserve exact Gemma-4 softcap!
(.def (DFlashBlockTopKEntropyOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-parallel-topk-entropy
  op-kind: 'dflash-reduce dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 2 bk: 256 bank-pad: 0 warps: 8 min-batch: 4 max-batch: 16
  sram-bytes: 2112 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_block_topk_entropy_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_block_topk_entropy_b
        ((ro float logits 0) (ro uint frspec_ids 1)
         (rw uint out_toks 2) (rw float out_meta 3)
         (const uint K_fr 4) (const uint Bd 5) (const float softcap 6))
        (decl uint r (gid-x))
        (if (>= r Bd) ((return)))
        (decl ulong lbase (* (call ulong r) (call ulong K_fr)))
        (local-array float sV 256)
        (local-array uint  sI 256)
        (local-array float sZ 8)
        (local-array float sE 8)
        (local-array float sTopV 2)
        (decl float v0 (neg (f 1e+30))) (decl uint i0 (u 0))
        (decl float v1 (neg (f 1e+30))) (decl uint i1 (u 0))
        (for (decl uint i tid) (< i K_fr) (+= i (u 256))
          ;; Strict monotonicity of `s * tanh(x / s)` (`s > 0`): find raw Top-2 first
          ;; (saving 524K `tanh` ops/wave) and apply `softcap` ONCE to `wv` & ONCE in Pass 2
          ;; so `m = sTopV[0] == max_i cv_i` (zero double-softcap `p0` collapse!).
          (decl float v (ref logits (+ lbase (call ulong i))))
          (if (> v v0)
            ((set! v1 v0) (set! i1 i0) (set! v0 v) (set! i0 i))
            ((if (> v v1) ((set! v1 v) (set! i1 i))))))
        (for (decl uint k (u 0)) (< k (u 2)) (++ k)
          (set! (ref sV tid) v0)
          (set! (ref sI tid) i0)
          (barrier)
          (for (decl uint st (u 128)) (> st (u 0)) (set! st (shr st (u 1)))
            (if (< tid st)
              ((decl float rv (ref sV (+ tid st)))
               (decl uint  ri (ref sI (+ tid st)))
               (if (or (> rv (ref sV tid)) (and (== rv (ref sV tid)) (< ri (ref sI tid))))
                 ((set! (ref sV tid) rv) (set! (ref sI tid) ri)))))
            (barrier))
          (decl float wv (ref sV (int 0)))
          (decl uint  wi (ref sI (int 0)))
          (if (== tid (u 0))
            ((decl float wv_sc (?: (> softcap (f 0.0))
                                   (* softcap (call tanh (call clamp (/ wv softcap) (neg (f 20.0)) (f 20.0))))
                                   wv))
             (set! (ref sTopV k) wv_sc)
             (set! (ref out_toks (+ (shl r (u 1)) k)) (?: (< wi K_fr) (ref frspec_ids wi) (u 0)))))
          (if (and (== i0 wi) (== v0 wv))
            ((set! v0 v1) (set! i0 i1) (set! v1 (neg (f 1e+30))) (set! i1 (u 0))))
          (barrier))
        (decl float m (ref sTopV (int 0)))
        ;; Exact Monotonic Softcap Inverse Cutoff (`dflash_monotone_softcap_cutoff_exact_sound`):
        ;; For `softcap > 0`, `f(v) = s * tanh(v / s)` is strictly increasing. Precomputing
        ;; `lv_cut = 0.5 * s * log((1 + r_cut) / (1 - r_cut))` for `c_cut = m - 30.0` whenever
        ;; `|c_cut| < 0.9995 * s` skips >95% of `tanh()` + `exp()` transcendentals while keeping
        ;; total pruned tail mass `<= K_fr * exp(-30) < 0.1 ULP_f32(1.0)` for all `K_fr <= 65536`.
        (decl float c_cut (- m (f 30.0)))
        (decl float lv_cut (neg (f 1e+30)))
        (if (> softcap (f 0.0))
          ((decl float lim (* softcap (f 0.9995)))
           (if (and (> c_cut (neg lim)) (< c_cut lim))
             ((decl float r_cut (/ c_cut softcap))
              (set! lv_cut (* (* (f 0.5) softcap) (call log (/ (+ (f 1.0) r_cut) (- (f 1.0) r_cut))))))))
          ((set! lv_cut c_cut)))
        (decl float zl (f 0.0)) (decl float el (f 0.0))
        (for (decl uint i tid) (< i K_fr) (+= i (u 256))
          (decl float lv (ref logits (+ lbase (call ulong i))))
          (if (> lv lv_cut)
            ((decl float cv (?: (> softcap (f 0.0))
                                (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0))))
                                lv))
             (decl float x (- cv m))
             (if (> x (neg (f 30.0)))
               ((decl float ex (call exp x)) (+= zl ex) (+= el (* ex x)))))))
        (set! zl (warp-sum zl))
        (set! el (warp-sum el))
        (if (== lane (u 0)) ((set! (ref sZ sg) zl) (set! (ref sE sg) el)))
        (barrier)
        (if (== tid (u 0))
          ((decl float Z (f 0.0)) (decl float E (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= Z (ref sZ w)) (+= E (ref sE w)))
           (decl float invZ (?: (> Z (f 0.0)) (/ (f 1.0) Z) (f 0.0)))
           (decl float p0 invZ)
           (decl float p1 (* (call exp (- (ref sTopV (int 1)) m)) invZ))
           (decl float h_nats (?: (> Z (f 0.0)) (- (call log Z) (/ E Z)) (f 0.0)))
           (decl float h_bits (* (call max (f 0.0) h_nats) (f 1.44269504)))
           (decl uint mb (shl r (u 2)))
           (set! (ref out_meta mb) p0)
           (set! (ref out_meta (+ mb (u 1))) p1)
           (set! (ref out_meta (+ mb (u 2))) h_bits)
           (set! (ref out_meta (+ mb (u 3))) (- m (ref sTopV (int 1)))))))))

;; 8b. Single-Read Register-Resident Split-K Stage 1 (`mg_dflash_topk_splitk_b`):
;;     `gx = n_splits` (`S = clamp(cdiv(K_fr, 2048), 1, 32)`), `gy = B_d`, `bx = 256`.
;;     Proven by `dflash_splitk_partitioned_entropy_merge_exact_sound`:
;;       - Lifts GPU occupancy `16x` (`128` TGs vs `8` TGs at `K_fr=32768, B_d=8`) with ZERO hardcoded core counts.
;;       - Loads each chunk (`<= 2048` logits = `<= 8` floats/thread) ONCE into registers `rv0..rv7` (2x less DRAM traffic).
;;       - Applies exact interior-guarded monotone softcap inverse cutoff `m_s - 30 <= M - 30` strictly from registers.
(.def (DFlashBlockTopKSplitKOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-parallel-topk-splitk
  op-kind: 'dflash-reduce dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 32 bk: 256 bank-pad: 0 warps: 8 min-batch: 4 max-batch: 16
  sram-bytes: 2144 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_topk_splitk_b"
  .emit-ast:
    (lambda (L)
      (let* ((rs '(0 1 2 3 4 5 6 7))
             (rvs (lambda (k) (%df-sym "rv" k))))
        (tile-kernel-2d-tid L 'mg_dflash_topk_splitk_b
          ((ro float logits 0) (rw float part_f32 1) (rw uint part_u32 2)
           (const uint K_fr 3) (const uint Bd 4) (const uint n_splits 5) (const float softcap 6))
          (decl uint s (gid-x))
          (decl uint r (gid-y))
          (if (or (>= s n_splits) (>= r Bd)) ((return)))
          (decl uint chunk_len (/ (- (+ K_fr n_splits) (u 1)) n_splits))
          (decl uint c0 (* s chunk_len))
          (decl uint c1 (call min K_fr (+ c0 chunk_len)))
          (decl ulong pslot (+ (* (call ulong r) (call ulong n_splits)) (call ulong s)))
          (decl ulong pb (* pslot (ul 6)))
          (decl ulong ib (* pslot (ul 2)))
          (if (>= c0 c1)
            ((if (== tid (u 0))
               ((set! (ref part_f32 pb) (neg (f 1e+30)))
                (set! (ref part_f32 (+ pb (ul 1))) (neg (f 1e+30)))
                (set! (ref part_f32 (+ pb (ul 2))) (neg (f 1e+30)))
                (set! (ref part_f32 (+ pb (ul 3))) (neg (f 1e+30)))
                (set! (ref part_f32 (+ pb (ul 4))) (f 0.0))
                (set! (ref part_f32 (+ pb (ul 5))) (f 0.0))
                (set! (ref part_u32 ib) (u 4294967295))
                (set! (ref part_u32 (+ ib (ul 1))) (u 4294967295))))
             (return)))
          (decl ulong lbase (* (call ulong r) (call ulong K_fr)))
          (local-array float sV 256)
          (local-array uint  sI 256)
          (local-array float sZ 8)
          (local-array float sE 8)
          (local-array float sTopRaw 2)
          (local-array uint  sTopIdx 2)
          (local-array float sTopSc 2)
          (decl float v0 (neg (f 1e+30))) (decl uint i0 (u 4294967295))
          (decl float v1 (neg (f 1e+30))) (decl uint i1 (u 4294967295))
          (for-unroll (u rs)
            (decl float ,(rvs u) (neg (f 1e+30))))
          ;; Pass 1 (ONLY global DRAM read): load <= 8 logits/thread into registers & find local Top-2
          (for-unroll (u rs)
            (scope
              (decl uint idx (+ (+ c0 tid) (u ,(* u 256))))
              (if (< idx c1)
                ((decl float v (ref logits (+ lbase (call ulong idx))))
                 (set! ,(rvs u) v)
                 (if (> v v0)
                   ((set! v1 v0) (set! i1 i0) (set! v0 v) (set! i0 idx))
                   ((if (> v v1) ((set! v1 v) (set! i1 idx)))))))))
          (for (decl uint k (u 0)) (< k (u 2)) (++ k)
            (set! (ref sV tid) v0)
            (set! (ref sI tid) i0)
            (barrier)
            (for (decl uint st (u 128)) (> st (u 0)) (set! st (shr st (u 1)))
              (if (< tid st)
                ((decl float rv (ref sV (+ tid st)))
                 (decl uint  ri (ref sI (+ tid st)))
                 (if (or (> rv (ref sV tid)) (and (== rv (ref sV tid)) (< ri (ref sI tid))))
                   ((set! (ref sV tid) rv) (set! (ref sI tid) ri)))))
              (barrier))
            (decl float wv (ref sV (int 0)))
            (decl uint  wi (ref sI (int 0)))
            (if (== tid (u 0))
              ((decl float wv_sc (?: (> softcap (f 0.0))
                                     (* softcap (call tanh (call clamp (/ wv softcap) (neg (f 20.0)) (f 20.0))))
                                     wv))
               (set! (ref sTopRaw k) wv)
               (set! (ref sTopIdx k) wi)
               (set! (ref sTopSc k) wv_sc)))
            (if (and (== i0 wi) (== v0 wv))
              ((set! v0 v1) (set! i0 i1) (set! v1 (neg (f 1e+30))) (set! i1 (u 4294967295))))
            (barrier))
          (decl float ms (ref sTopSc (int 0)))
          (decl float c_cut (- ms (f 30.0)))
          (decl float lv_cut (neg (f 1e+30)))
          (if (> softcap (f 0.0))
            ((decl float lim (* softcap (f 0.9995)))
             (if (and (> c_cut (neg lim)) (< c_cut lim))
               ((decl float r_cut (/ c_cut softcap))
                (set! lv_cut (* (* (f 0.5) softcap) (call log (/ (+ (f 1.0) r_cut) (- (f 1.0) r_cut))))))))
            ((set! lv_cut c_cut)))
          ;; Pass 2 (100% register-resident, ZERO second global DRAM read!)
          (decl float zl (f 0.0)) (decl float el (f 0.0))
          (for-unroll (u rs)
            (scope
              (decl uint idx (+ (+ c0 tid) (u ,(* u 256))))
              (if (and (< idx c1) (> ,(rvs u) lv_cut))
                ((decl float cv (?: (> softcap (f 0.0))
                                    (* softcap (call tanh (call clamp (/ ,(rvs u) softcap) (neg (f 20.0)) (f 20.0))))
                                    ,(rvs u)))
                 (decl float x (- cv ms))
                 (if (> x (neg (f 30.0)))
                   ((decl float ex (call exp x)) (+= zl ex) (+= el (* ex x))))))))
          (set! zl (warp-sum zl))
          (set! el (warp-sum el))
          (if (== lane (u 0)) ((set! (ref sZ sg) zl) (set! (ref sE sg) el)))
          (barrier)
          (if (== tid (u 0))
            ((decl float Zs (f 0.0)) (decl float Es (f 0.0))
             (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= Zs (ref sZ w)) (+= Es (ref sE w)))
             (set! (ref part_f32 pb) (ref sTopRaw (int 0)))
             (set! (ref part_f32 (+ pb (ul 1))) (ref sTopRaw (int 1)))
             (set! (ref part_f32 (+ pb (ul 2))) ms)
             (set! (ref part_f32 (+ pb (ul 3))) (ref sTopSc (int 1)))
             (set! (ref part_f32 (+ pb (ul 4))) Zs)
             (set! (ref part_f32 (+ pb (ul 5))) Es)
             (set! (ref part_u32 ib) (ref sTopIdx (int 0)))
             (set! (ref part_u32 (+ ib (ul 1))) (ref sTopIdx (int 1)))))))))

;; 8c. Partitioned Exact Shannon Entropy + Top-2 Merge Stage 2 (`mg_dflash_topk_merge_b`):
;;     `gx = B_d`, `bx = 32` (1 warp per row for `n_splits <= 32`):
;;     Merges exact global Top-2 (including same-chunk runner-up) and applies exact shift law:
;;       `Z = sum_s Z_s * exp(m_s - M)`, `E = sum_s exp(m_s - M) * (E_s + Z_s * (m_s - M))`.
(.def (DFlashBlockTopKMergeOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-parallel-topk-merge
  op-kind: 'dflash-reduce dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 2 bk: 32 bank-pad: 0 warps: 1 min-batch: 4 max-batch: 16
  sram-bytes: 400 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_topk_merge_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_topk_merge_b
        ((ro float part_f32 0) (ro uint part_u32 1) (ro uint frspec_ids 2)
         (rw uint out_toks 3) (rw float out_meta 4)
         (const uint K_fr 5) (const uint Bd 6) (const uint n_splits 7))
        (decl uint r (gid-x))
        (if (>= r Bd) ((return)))
        (local-array float sV 32)
        (local-array uint  sI 32)
        (local-array float sM 32)
        (local-array float sTopM 2)
        (decl float rv0 (neg (f 1e+30))) (decl float rv1 (neg (f 1e+30)))
        (decl float ms  (neg (f 1e+30))) (decl float m1s (neg (f 1e+30)))
        (decl float Zs  (f 0.0))         (decl float Es  (f 0.0))
        (decl uint  ci0 (u 4294967295))  (decl uint  ci1 (u 4294967295))
        (if (< tid n_splits)
          ((decl ulong pslot (+ (* (call ulong r) (call ulong n_splits)) (call ulong tid)))
           (decl ulong pb (* pslot (ul 6)))
           (decl ulong ib (* pslot (ul 2)))
           (set! rv0 (ref part_f32 pb))
           (set! rv1 (ref part_f32 (+ pb (ul 1))))
           (set! ms  (ref part_f32 (+ pb (ul 2))))
           (set! m1s (ref part_f32 (+ pb (ul 3))))
           (set! Zs  (ref part_f32 (+ pb (ul 4))))
           (set! Es  (ref part_f32 (+ pb (ul 5))))
           (set! ci0 (ref part_u32 ib))
           (set! ci1 (ref part_u32 (+ ib (ul 1))))))
        (decl float m_cur ms)
        (for (decl uint k (u 0)) (< k (u 2)) (++ k)
          (set! (ref sV tid) rv0)
          (set! (ref sI tid) ci0)
          (set! (ref sM tid) m_cur)
          (barrier)
          (for (decl uint st (u 16)) (> st (u 0)) (set! st (shr st (u 1)))
            (if (< tid st)
              ((decl float rv (ref sV (+ tid st)))
               (decl uint  ri (ref sI (+ tid st)))
               (if (or (> rv (ref sV tid)) (and (== rv (ref sV tid)) (< ri (ref sI tid))))
                 ((set! (ref sV tid) rv)
                  (set! (ref sI tid) ri)
                  (set! (ref sM tid) (ref sM (+ tid st)))))))
            (barrier))
          (decl float wv (ref sV (int 0)))
          (decl uint  wi (ref sI (int 0)))
          (decl float wm (ref sM (int 0)))
          (if (== tid (u 0))
            ((set! (ref sTopM k) wm)
             (set! (ref out_toks (+ (shl r (u 1)) k)) (?: (< wi K_fr) (ref frspec_ids wi) (u 0)))))
          (if (and (== ci0 wi) (== rv0 wv))
            ((set! rv0 rv1) (set! ci0 ci1) (set! m_cur m1s)
             (set! rv1 (neg (f 1e+30))) (set! ci1 (u 4294967295)) (set! m1s (neg (f 1e+30)))))
          (barrier))
        (decl float M (ref sTopM (int 0)))
        (decl float dm (- ms M))
        (decl float sc (?: (and (< tid n_splits) (> Zs (f 0.0)) (> dm (neg (f 30.0)))) (call exp dm) (f 0.0)))
        (decl float Z (warp-sum (* Zs sc)))
        (decl float E (warp-sum (* sc (+ Es (* Zs dm)))))
        (if (== tid (u 0))
          ((decl float invZ (?: (> Z (f 0.0)) (/ (f 1.0) Z) (f 0.0)))
           (decl float p0 invZ)
           (decl float p1 (* (call exp (- (ref sTopM (int 1)) M)) invZ))
           (decl float h_nats (?: (> Z (f 0.0)) (- (call log Z) (/ E Z)) (f 0.0)))
           (decl float h_bits (* (call max (f 0.0) h_nats) (f 1.44269504)))
           (decl uint mb (shl r (u 2)))
           (set! (ref out_meta mb) p0)
           (set! (ref out_meta (+ mb (u 1))) p1)
           (set! (ref out_meta (+ mb (u 2))) h_bits)
           (set! (ref out_meta (+ mb (u 3))) (- M (ref sTopM (int 1)))))))))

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
    DFlashBlockTopKMergeOp.))

(def (emit-dflash-block-diffusion-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +dflash-block-op-catalog+))
