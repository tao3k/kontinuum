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
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

(export
  DFlashBlockSeedOp.
  DFlashBlockRmsNormOp.
  DFlashQ4BlockLinearOp.
  DFlashQ4BlockGluOp.
  DFlashCtxKvWriteOp.
  DFlashBidirBlockAttnOp.
  DFlashFrSpecBlockScoreOp.
  DFlashBlockTopKEntropyOp.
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
;;    `gx = n_kv`, `gy = n_rows`, `bx = 128`: rotates `ctx_kv[r]` at `base_pos + r`
;;    into `k_cache[base_pos + r]`, `v_cache[base_pos + r]` (`ctx_pos < max_ctx`).
(.def (DFlashCtxKvWriteOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-context-kv-writer
  op-kind: 'dflash-kv dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 16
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
;;    `gx = n_q`, `gy = B_d`, `bx = 128` (`hd <= 128`, `ctx_len + B_d <= max_ctx`).
;;    Row `q_row` attends over ALL `ctx_len` context KV slots `[0..ctx_len-1]` AND
;;    ALL `B_d` block slots `[0..B_d-1]` BIDIRECTIONALLY (no causal mask inside block!).
(.def (DFlashBidirBlockAttnOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-bidirectional-block-gqa-attn
  op-kind: 'dflash-attn dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 128 bank-pad: 0 warps: 4 min-batch: 4 max-batch: 16
  sram-bytes: 16 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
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
        (local-array float sDot 4)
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
          (decl float sc (* (+ (+ (ref sDot (int 0)) (ref sDot (int 1)))
                               (+ (ref sDot (int 2)) (ref sDot (int 3)))) inv_sd))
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
          (decl float sc (* (+ (+ (ref sDot (int 0)) (ref sDot (int 1)))
                               (+ (ref sDot (int 2)) (ref sDot (int 3)))) inv_sd))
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

;; 8. Parallel `B_d`-Row Top-2 + Shannon Entropy Reduction (`mg_dflash_block_topk_entropy_b`):
;;    `gx = B_d`, `bx = 256`: writes `out_toks[r*2..r*2+1]` and `out_meta[r*4..r*4+3]`
;;    (`[p0, p1, H_bits, margin]`), `<= 256 B` total host readback!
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
         (const uint K_fr 4) (const uint Bd 5))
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
            ((set! (ref sTopV k) wv)
             (set! (ref out_toks (+ (shl r (u 1)) k)) (?: (< wi K_fr) (ref frspec_ids wi) (u 0)))))
          (if (and (== i0 wi) (== v0 wv))
            ((set! v0 v1) (set! i0 i1) (set! v1 (neg (f 1e+30))) (set! i1 (u 0))))
          (barrier))
        (decl float m (ref sTopV (int 0)))
        (decl float zl (f 0.0)) (decl float el (f 0.0))
        (for (decl uint i tid) (< i K_fr) (+= i (u 256))
          (decl float x (- (ref logits (+ lbase (call ulong i))) m))
          (if (> x (neg (f 40.0)))
            ((decl float ex (call exp x)) (+= zl ex) (+= el (* ex x)))))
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

(def +dflash-block-op-catalog+
  (list
    DFlashBlockSeedOp.
    DFlashBlockRmsNormOp.
    DFlashQ4BlockLinearOp.
    DFlashQ4BlockGluOp.
    DFlashCtxKvWriteOp.
    DFlashBidirBlockAttnOp.
    (.cc DFlashFrSpecBlockScoreOp. dtype-sym: 'q4_0 qname: "q4_0" blk-shift: 5 blk-bytes: 18 dot-fn: 'mg_dot_q4_0)
    (.cc DFlashFrSpecBlockScoreOp. dtype-sym: 'q6_k qname: "q6_k" blk-shift: 8 blk-bytes: 210 dot-fn: 'mg_dot_q6_k)
    (.cc DFlashFrSpecBlockScoreOp. dtype-sym: 'q8_0 qname: "q8_0" blk-shift: 5 blk-bytes: 34 dot-fn: 'mg_dot_q8_0)
    DFlashBlockTopKEntropyOp.))

(def (emit-dflash-block-diffusion-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +dflash-block-op-catalog+))
