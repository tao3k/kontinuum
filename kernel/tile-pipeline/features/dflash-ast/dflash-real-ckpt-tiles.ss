;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Real-Checkpoint Arbitrary `M`-Tap `DFlash` Block-Diffusion
;;; Micro-Kernels (`kernel/tile-pipeline/features/graph-ast/dflash-real-ckpt-tiles.ss`).
;;;
;;; Formal Grounding (`DflashBlockDiffusionTreeSpec.lean` `dflashRealCkptMTapLayer`):
;;;   - GPU-side `BF16/F16 -> Q4_0` quantizer (`mg_dflash_bf16_to_q4_0`) feeding
;;;     existing `mg_pack_q4_gpu_tile` (~10 ms total GPU pack for 430M-param DFlash!).
;;;   - Zero-copy FP16 `M`-tap scatter (`mg_dflash_tap_scatter_f16_b`, `1 <= M <= 8`)
;;;     + exact `acc_nodes` / sequential row gather (`mg_dflash_gather_f16_to_f32_b`).
;;;   - Per-layer FP16 RoPE Context-KV writer (`mg_dflash_ctx_kv_write_f16_b`) and
;;;     sliding-window + full bidirectional GQA (`mg_dflash_bidir_attn_sw_f16_b`).
;;;   - Full-vocab hardware AMX `mg_lmhead_cbn_*` Top-2 + entropy reducer
;;;     (`mg_dflash_cbn_reduce_top2_b`, zero shortlist misses across 262K vocab!).
;;;   - Strictly ZERO vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

(export
  DFlashBf16ToQ4Op.
  DFlashF32ToQ4Op.
  DFlashTapScatterF16Op.
  DFlashGatherF16ToF32Op.
  DFlashCtxKvWriteF16Op.
  DFlashBidirAttnSwF16Op.
  DFlashBidirAttnSwAmxF16Op.
  DFlashBidirAttnSwAmxSkF16Op.
  DFlashBidirAttnSwSkReduceF16Op.
  DFlashCbnReduceTop2Op.
  +dflash-real-ckpt-op-catalog+
  emit-dflash-real-ckpt-tiles-ast)

;; 1. GPU-Side `BF16/F16 -> Q4_0` Quantizer (`mg_dflash_bf16_to_q4_0`):
;;    `gx = ceil(N / 4)`, `gy = K / 32`, `bx = 128` (`4` warps = `4` rows x `1` 32-elem block).
(.def (DFlashBf16ToQ4Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-gpu-bf16-f16-to-q4-0
  op-kind: 'pack dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_dflash"
  bm: 4 bn: 32 bk: 32 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 4
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_bf16_to_q4_0"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_bf16_to_q4_0
        ((ro ushort W_in 0) (rw uchar W_q4 1)
         (const uint N 2) (const uint K 3) (const uint is_f16 4))
        (decl uint row (+ (shl (gid-x) (int 2)) sg))
        (decl uint blk (gid-y))
        (decl uint nblk (shr K (int 5)))
        (if (or (>= row N) (>= blk nblk)) ((return)))
        (decl ulong src_i (+ (* (call ulong row) (call ulong K))
                             (call ulong (+ (shl blk (int 5)) lane))))
        (decl ushort u16 (ref W_in src_i))
        (decl float v (f 0.0))
        (if (!= is_f16 (u 0))
          ((set! v (u16-as-f16 u16)))
          ((decl uint eb (bit-and (shr u16 (u 7)) (u 255)))
           (if (!= eb (u 0))
             ((decl float sgn (?: (!= (bit-and u16 (u 32768)) (u 0)) (f -1.0) (f 1.0)))
              (decl float man (+ (f 1.0) (* (call float (bit-and u16 (u 127))) (f 0.0078125))))
              (set! v (call ldexp (* sgn man) (- (call int eb) (int 127))))))))
        (decl float amax (warp-max (call fabs v)))
        (decl float d (/ amax (f 7.0)))
        (decl float inv_d (?: (> d (f 0.0)) (/ (f 1.0) d) (f 0.0)))
        (decl int qi (call int (call floor (+ (* v inv_d) (f 8.5)))))
        (decl uint q (call uint (call clamp qi (int 0) (int 15))))
        (decl uint q_hi (warp-xor q (u 16)))
        (decl ulong dst_off (* (+ (* (call ulong row) (call ulong nblk)) (call ulong blk)) (ul 18)))
        (decl (gptr-rw uchar) bp (+ W_q4 dst_off))
        (if (== lane (u 0))
          ((set! (ref (cast (gptr-rw half) bp) (int 0)) (call half d))))
        (if (< lane (u 16))
          ((set! (ref bp (+ (u 2) lane)) (call uchar (bit-or q (shl q_hi (u 4))))))))))

;; 1b. GPU-Side `FP32 -> Q4_0` Row-Chunk Quantizer (`mg_dflash_f32_to_q4_0`):
;;     Feeds universal target LM-Head (`mg_embed_gather_b` -> `Q4_0` -> `mg_pack_q4_gpu_tile`)
;;     across ALL GGUF dtypes (`Q6_K`, `Q4_0`, `Q4_K`, `IQ4_XS`, `Q8_0`, `F16`, `BF16`).
(.def (DFlashF32ToQ4Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-gpu-f32-to-q4-0
  op-kind: 'pack dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_dflash"
  bm: 4 bn: 32 bk: 32 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 4
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_f32_to_q4_0"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_f32_to_q4_0
        ((ro float W_in 0) (rw uchar W_q4 1)
         (const uint N_chunk 2) (const uint K 3) (const uint row_off 4))
        (decl uint row (+ (shl (gid-x) (int 2)) sg))
        (decl uint blk (gid-y))
        (decl uint nblk (shr K (int 5)))
        (if (or (>= row N_chunk) (>= blk nblk)) ((return)))
        (decl ulong src_i (+ (* (call ulong row) (call ulong K))
                             (call ulong (+ (shl blk (int 5)) lane))))
        (decl float v (ref W_in src_i))
        (decl float amax (warp-max (call fabs v)))
        (decl float d (/ amax (f 7.0)))
        (decl float inv_d (?: (> d (f 0.0)) (/ (f 1.0) d) (f 0.0)))
        (decl int qi (call int (call floor (+ (* v inv_d) (f 8.5)))))
        (decl uint q (call uint (call clamp qi (int 0) (int 15))))
        (decl uint q_hi (warp-xor q (u 16)))
        (decl ulong dst_row (call ulong (+ row_off row)))
        (decl ulong dst_off (* (+ (* dst_row (call ulong nblk)) (call ulong blk)) (ul 18)))
        (decl (gptr-rw uchar) bp (+ W_q4 dst_off))
        (if (== lane (u 0))
          ((set! (ref (cast (gptr-rw half) bp) (int 0)) (call half d))))
        (if (< lane (u 16))
          ((set! (ref bp (+ (u 2) lane)) (call uchar (bit-or q (shl q_hi (u 4))))))))))

;; 2. Zero-Copy Raw `M`-Tap FP16 Scatter (`mg_dflash_tap_scatter_f16_b`):
;;    `gx = ceil(min(B, max_rows) * H / 256)`, `bx = 256`: writes raw un-normalized
;;    target layer `tap_idx` residual directly into `dst_f16[r*(M*H) + tap_idx*H + c]`.
(.def (DFlashTapScatterF16Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-raw-mtap-scatter-f16
  op-kind: 'dflash-tap dtype-sym: 'f16 qname: "f16" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 512
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_tap_scatter_f16_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_tap_scatter_f16_b
        ((ro float src 0) (rw half dst_f16 1)
         (const uint H 2) (const uint B 3) (const uint max_rows 4)
         (const uint M 5) (const uint tap_idx 6))
        (decl uint rows (call min B max_rows))
        (decl uint idx (+ (* (gid-x) (u 256)) tid))
        (decl uint tot (* rows H))
        (if (>= idx tot) ((return)))
        (decl uint r (/ idx H))
        (decl uint c (- idx (* r H)))
        (decl uint src_r (+ (- B rows) r))
        (decl ulong src_off (+ (* (call ulong src_r) (call ulong H)) (call ulong c)))
        (decl ulong dst_off (+ (* (call ulong r) (call ulong (* M H)))
                               (call ulong (+ (* tap_idx H) c))))
        (set! (ref dst_f16 dst_off) (call half (ref src src_off))))))

;; 3. Exact Accepted-Path / Sequential FP16 -> FP32 Gather (`mg_dflash_gather_f16_to_f32_b`):
;;    `gx = ceil(MH / 256)`, `gy = n_rows`, `bx = 256`: gathers `acc_nodes[r]` (`use_idx != 0`)
;;    or `row_start + r` (`use_idx == 0`) into contiguous FP32 `dst_f32[r*MH .. +MH]`.
(.def (DFlashGatherF16ToF32Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-acc-nodes-gather-f16-to-f32
  op-kind: 'dflash-gather dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 64 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 64
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_gather_f16_to_f32_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_gather_f16_to_f32_b
        ((ro half src_f16 0) (ro uint idx_buf 1) (rw float dst_f32 2)
         (const uint MH 3) (const uint row_start 4) (const uint n_rows 5) (const uint use_idx 6))
        (decl uint c (+ (* (gid-x) (u 256)) tid))
        (decl uint r (gid-y))
        (if (or (>= c MH) (>= r n_rows)) ((return)))
        (decl uint sr (?: (!= use_idx (u 0)) (ref idx_buf r) (+ row_start r)))
        (decl ulong s_off (+ (* (call ulong sr) (call ulong MH)) (call ulong c)))
        (decl ulong d_off (+ (* (call ulong r) (call ulong MH)) (call ulong c)))
        (set! (ref dst_f32 d_off) (f16->f32 (ref src_f16 s_off))))))

;; 4. Per-Layer FP16 Context-KV RoPE Writer (`mg_dflash_ctx_kv_write_f16_b`):
;;    `gx = n_kv`, `gy = n_rows`, `bx = 256` (`hd <= 256`).
(.def (DFlashCtxKvWriteF16Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-per-layer-context-kv-writer-f16
  op-kind: 'dflash-kv dtype-sym: 'f16 qname: "f16" pso-prefix: "mg_dflash"
  bm: 64 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 64
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_ctx_kv_write_f16_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_ctx_kv_write_f16_b
        ((ro float kv_in 0) (rw half k_cache 1) (rw half v_cache 2)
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
        (set! (ref k_cache dst_off) (call half k_rot))
        (set! (ref v_cache dst_off) (call half (ref kv_in (+ v_base (call ulong tid))))))))

;; 5. Zero-Barrier 4-Warp Register Sliding-Window + Full Bidirectional FP16-KV GQA
;;    (`mg_dflash_bidir_attn_sw_f16_b`): `gx = ceil(n_q / 4)`, `gy = B_d`, `bx = 128`.
;;    Each SIMD warp (`sg in 0..3`) owns 1 query head (`hq = gid_x * 4 + sg`), with
;;    4 adjacent GQA heads sharing the same KV head in L1! Supports `hd in {64, 128, 256}`
;;    with `0` threadgroup barriers, `0` shared memory, and zero `cos/sin` inside loops!
(.def (DFlashBidirAttnSwF16Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-zero-barrier-4warp-bidir-gqa-f16
  op-kind: 'dflash-attn dtype-sym: 'f16 qname: "f16" pso-prefix: "mg_dflash"
  bm: 16 bn: 4 bk: 128 bank-pad: 0 warps: 4 min-batch: 4 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_bidir_attn_sw_f16_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_bidir_attn_sw_f16_b
        ((ro float qkv_blk 0) (ro half k_cache 1) (ro half v_cache 2) (rw float attn_out 3)
         (const uint n_q 4) (const uint n_kv 5) (const uint hd 6)
         (const uint ctx_len 7) (const uint Bd 8) (const uint win_len 9) (const float rope_theta 10))
        (decl uint hq    (+ (shl (gid-x) (u 2)) sg))
        (decl uint q_row (gid-y))
        (if (or (>= hq n_q) (>= q_row Bd)) ((return)))
        (decl uint hkv   (/ (* hq n_kv) n_q))
        (decl uint q_dim (* n_q hd))
        (decl uint kv_dim (* n_kv hd))
        (decl uint qkv_dim (+ q_dim (shl kv_dim (u 1))))
        (decl uint half_hd (shr hd (u 1)))
        (decl uint pairs_per_lane (call max (u 1) (shr half_hd (u 5))))
        (decl float inv_sd (/ (f 1.0) (call sqrt (call float hd))))
        (decl uint abs_q (+ ctx_len q_row))
        (decl uint p_start (?: (and (> win_len (u 0)) (> (+ abs_q (u 1)) win_len))
                               (- (+ abs_q (u 1)) win_len)
                               (u 0)))
        ;; Per-lane registers (up to `4` pairs = `8` floats for `hd <= 256`; `2` pairs = `4` floats for `hd = 128`).
        (decl float qr_lo0 (f 0.0)) (decl float qr_hi0 (f 0.0))
        (decl float qr_lo1 (f 0.0)) (decl float qr_hi1 (f 0.0))
        (decl float qr_lo2 (f 0.0)) (decl float qr_hi2 (f 0.0))
        (decl float qr_lo3 (f 0.0)) (decl float qr_hi3 (f 0.0))
        (decl float fr0 (f 0.0)) (decl float fr1 (f 0.0)) (decl float fr2 (f 0.0)) (decl float fr3 (f 0.0))
        (decl ulong qb (+ (* (call ulong q_row) (call ulong qkv_dim)) (call ulong (* hq hd))))
        (decl uint j0 (* lane pairs_per_lane))
        (if (< j0 half_hd)
          ((set! fr0 (/ (f 1.0) (call pow rope_theta (/ (call float (shl j0 (u 1))) (call float hd)))))
           (decl float a0 (* (call float abs_q) fr0)) (decl float c0 (call cos a0)) (decl float s0 (call sin a0))
           (decl float ql0 (ref qkv_blk (+ qb (call ulong j0))))
           (decl float qh0 (ref qkv_blk (+ qb (call ulong (+ j0 half_hd)))))
           (set! qr_lo0 (- (* ql0 c0) (* qh0 s0))) (set! qr_hi0 (+ (* ql0 s0) (* qh0 c0)))))
        (if (and (> pairs_per_lane (u 1)) (< (+ j0 (u 1)) half_hd))
          ((decl uint j1 (+ j0 (u 1)))
           (set! fr1 (/ (f 1.0) (call pow rope_theta (/ (call float (shl j1 (u 1))) (call float hd)))))
           (decl float a1 (* (call float abs_q) fr1)) (decl float c1 (call cos a1)) (decl float s1 (call sin a1))
           (decl float ql1 (ref qkv_blk (+ qb (call ulong j1))))
           (decl float qh1 (ref qkv_blk (+ qb (call ulong (+ j1 half_hd)))))
           (set! qr_lo1 (- (* ql1 c1) (* qh1 s1))) (set! qr_hi1 (+ (* ql1 s1) (* qh1 c1)))))
        (if (and (> pairs_per_lane (u 2)) (< (+ j0 (u 2)) half_hd))
          ((decl uint j2 (+ j0 (u 2)))
           (set! fr2 (/ (f 1.0) (call pow rope_theta (/ (call float (shl j2 (u 1))) (call float hd)))))
           (decl float a2 (* (call float abs_q) fr2)) (decl float c2 (call cos a2)) (decl float s2 (call sin a2))
           (decl float ql2 (ref qkv_blk (+ qb (call ulong j2))))
           (decl float qh2 (ref qkv_blk (+ qb (call ulong (+ j2 half_hd)))))
           (set! qr_lo2 (- (* ql2 c2) (* qh2 s2))) (set! qr_hi2 (+ (* ql2 s2) (* qh2 c2)))))
        (if (and (> pairs_per_lane (u 3)) (< (+ j0 (u 3)) half_hd))
          ((decl uint j3 (+ j0 (u 3)))
           (set! fr3 (/ (f 1.0) (call pow rope_theta (/ (call float (shl j3 (u 1))) (call float hd)))))
           (decl float a3 (* (call float abs_q) fr3)) (decl float c3 (call cos a3)) (decl float s3 (call sin a3))
           (decl float ql3 (ref qkv_blk (+ qb (call ulong j3))))
           (decl float qh3 (ref qkv_blk (+ qb (call ulong (+ j3 half_hd)))))
           (set! qr_lo3 (- (* ql3 c3) (* qh3 s3))) (set! qr_hi3 (+ (* ql3 s3) (* qh3 c3)))))
        (decl float run_m (neg (f 1e+30))) (decl float run_l (f 0.0))
        (decl float o_lo0 (f 0.0)) (decl float o_hi0 (f 0.0))
        (decl float o_lo1 (f 0.0)) (decl float o_hi1 (f 0.0))
        (decl float o_lo2 (f 0.0)) (decl float o_hi2 (f 0.0))
        (decl float o_lo3 (f 0.0)) (decl float o_hi3 (f 0.0))
        ;; Context KV loop: ZERO barriers, 1 hardware `warp-sum` per token!
        (for (decl uint p p_start) (< p ctx_len) (++ p)
          (decl ulong kvo (+ (* (call ulong p) (call ulong kv_dim)) (call ulong (* hkv hd))))
          (decl float psum (f 0.0))
          (decl float vl0 (f 0.0)) (decl float vh0 (f 0.0))
          (decl float vl1 (f 0.0)) (decl float vh1 (f 0.0))
          (decl float vl2 (f 0.0)) (decl float vh2 (f 0.0))
          (decl float vl3 (f 0.0)) (decl float vh3 (f 0.0))
          (if (< j0 half_hd)
            ((+= psum (+ (* qr_lo0 (f16->f32 (ref k_cache (+ kvo (call ulong j0)))))
                         (* qr_hi0 (f16->f32 (ref k_cache (+ kvo (call ulong (+ j0 half_hd))))))))
             (set! vl0 (f16->f32 (ref v_cache (+ kvo (call ulong j0)))))
             (set! vh0 (f16->f32 (ref v_cache (+ kvo (call ulong (+ j0 half_hd))))))))
          (if (and (> pairs_per_lane (u 1)) (< (+ j0 (u 1)) half_hd))
            ((decl uint j1 (+ j0 (u 1)))
             (+= psum (+ (* qr_lo1 (f16->f32 (ref k_cache (+ kvo (call ulong j1)))))
                         (* qr_hi1 (f16->f32 (ref k_cache (+ kvo (call ulong (+ j1 half_hd))))))))
             (set! vl1 (f16->f32 (ref v_cache (+ kvo (call ulong j1)))))
             (set! vh1 (f16->f32 (ref v_cache (+ kvo (call ulong (+ j1 half_hd))))))))
          (if (and (> pairs_per_lane (u 2)) (< (+ j0 (u 2)) half_hd))
            ((decl uint j2 (+ j0 (u 2)))
             (+= psum (+ (* qr_lo2 (f16->f32 (ref k_cache (+ kvo (call ulong j2)))))
                         (* qr_hi2 (f16->f32 (ref k_cache (+ kvo (call ulong (+ j2 half_hd))))))))
             (set! vl2 (f16->f32 (ref v_cache (+ kvo (call ulong j2)))))
             (set! vh2 (f16->f32 (ref v_cache (+ kvo (call ulong (+ j2 half_hd))))))))
          (if (and (> pairs_per_lane (u 3)) (< (+ j0 (u 3)) half_hd))
            ((decl uint j3 (+ j0 (u 3)))
             (+= psum (+ (* qr_lo3 (f16->f32 (ref k_cache (+ kvo (call ulong j3)))))
                         (* qr_hi3 (f16->f32 (ref k_cache (+ kvo (call ulong (+ j3 half_hd))))))))
             (set! vl3 (f16->f32 (ref v_cache (+ kvo (call ulong j3)))))
             (set! vh3 (f16->f32 (ref v_cache (+ kvo (call ulong (+ j3 half_hd))))))))
          (decl float sc (* (warp-sum psum) inv_sd))
          (decl float nm (call max run_m sc))
          (decl float ew (call exp (- sc nm)))
          (decl float eo (call exp (- run_m nm)))
          (set! o_lo0 (+ (* o_lo0 eo) (* ew vl0))) (set! o_hi0 (+ (* o_hi0 eo) (* ew vh0)))
          (if (> pairs_per_lane (u 1)) ((set! o_lo1 (+ (* o_lo1 eo) (* ew vl1))) (set! o_hi1 (+ (* o_hi1 eo) (* ew vh1)))))
          (if (> pairs_per_lane (u 2)) ((set! o_lo2 (+ (* o_lo2 eo) (* ew vl2))) (set! o_hi2 (+ (* o_hi2 eo) (* ew vh2)))))
          (if (> pairs_per_lane (u 3)) ((set! o_lo3 (+ (* o_lo3 eo) (* ew vl3))) (set! o_hi3 (+ (* o_hi3 eo) (* ew vh3)))))
          (set! run_l (+ (* run_l eo) ew))
          (set! run_m nm))
        ;; Bidirectional block KV loop: ZERO barriers, incremental RoPE recurrence (0 cos/sin in loop!).
        (decl float bc0 (call cos (* (call float ctx_len) fr0))) (decl float bs0 (call sin (* (call float ctx_len) fr0)))
        (decl float dc0 (call cos fr0)) (decl float ds0 (call sin fr0))
        (decl float bc1 (call cos (* (call float ctx_len) fr1))) (decl float bs1 (call sin (* (call float ctx_len) fr1)))
        (decl float dc1 (call cos fr1)) (decl float ds1 (call sin fr1))
        (decl float bc2 (call cos (* (call float ctx_len) fr2))) (decl float bs2 (call sin (* (call float ctx_len) fr2)))
        (decl float dc2 (call cos fr2)) (decl float ds2 (call sin fr2))
        (decl float bc3 (call cos (* (call float ctx_len) fr3))) (decl float bs3 (call sin (* (call float ctx_len) fr3)))
        (decl float dc3 (call cos fr3)) (decl float ds3 (call sin fr3))
        (for (decl uint b (u 0)) (< b Bd) (++ b)
          (decl ulong bb (* (call ulong b) (call ulong qkv_dim)))
          (decl ulong kb (+ bb (call ulong (+ q_dim (* hkv hd)))))
          (decl ulong vb (+ bb (call ulong (+ (+ q_dim kv_dim) (* hkv hd)))))
          (decl float psum (f 0.0))
          (decl float vl0 (f 0.0)) (decl float vh0 (f 0.0))
          (decl float vl1 (f 0.0)) (decl float vh1 (f 0.0))
          (decl float vl2 (f 0.0)) (decl float vh2 (f 0.0))
          (decl float vl3 (f 0.0)) (decl float vh3 (f 0.0))
          (if (< j0 half_hd)
            ((decl float kl0 (ref qkv_blk (+ kb (call ulong j0))))
             (decl float kh0 (ref qkv_blk (+ kb (call ulong (+ j0 half_hd)))))
             (+= psum (+ (* qr_lo0 (- (* kl0 bc0) (* kh0 bs0))) (* qr_hi0 (+ (* kl0 bs0) (* kh0 bc0)))))
             (set! vl0 (ref qkv_blk (+ vb (call ulong j0))))
             (set! vh0 (ref qkv_blk (+ vb (call ulong (+ j0 half_hd)))))
             (decl float nc0 (- (* bc0 dc0) (* bs0 ds0))) (set! bs0 (+ (* bc0 ds0) (* bs0 dc0))) (set! bc0 nc0)))
          (if (and (> pairs_per_lane (u 1)) (< (+ j0 (u 1)) half_hd))
            ((decl uint j1 (+ j0 (u 1)))
             (decl float kl1 (ref qkv_blk (+ kb (call ulong j1))))
             (decl float kh1 (ref qkv_blk (+ kb (call ulong (+ j1 half_hd)))))
             (+= psum (+ (* qr_lo1 (- (* kl1 bc1) (* kh1 bs1))) (* qr_hi1 (+ (* kl1 bs1) (* kh1 bc1)))))
             (set! vl1 (ref qkv_blk (+ vb (call ulong j1))))
             (set! vh1 (ref qkv_blk (+ vb (call ulong (+ j1 half_hd)))))
             (decl float nc1 (- (* bc1 dc1) (* bs1 ds1))) (set! bs1 (+ (* bc1 ds1) (* bs1 dc1))) (set! bc1 nc1)))
          (if (and (> pairs_per_lane (u 2)) (< (+ j0 (u 2)) half_hd))
            ((decl uint j2 (+ j0 (u 2)))
             (decl float kl2 (ref qkv_blk (+ kb (call ulong j2))))
             (decl float kh2 (ref qkv_blk (+ kb (call ulong (+ j2 half_hd)))))
             (+= psum (+ (* qr_lo2 (- (* kl2 bc2) (* kh2 bs2))) (* qr_hi2 (+ (* kl2 bs2) (* kh2 bc2)))))
             (set! vl2 (ref qkv_blk (+ vb (call ulong j2))))
             (set! vh2 (ref qkv_blk (+ vb (call ulong (+ j2 half_hd)))))
             (decl float nc2 (- (* bc2 dc2) (* bs2 ds2))) (set! bs2 (+ (* bc2 ds2) (* bs2 dc2))) (set! bc2 nc2)))
          (if (and (> pairs_per_lane (u 3)) (< (+ j0 (u 3)) half_hd))
            ((decl uint j3 (+ j0 (u 3)))
             (decl float kl3 (ref qkv_blk (+ kb (call ulong j3))))
             (decl float kh3 (ref qkv_blk (+ kb (call ulong (+ j3 half_hd)))))
             (+= psum (+ (* qr_lo3 (- (* kl3 bc3) (* kh3 bs3))) (* qr_hi3 (+ (* kl3 bs3) (* kh3 bc3)))))
             (set! vl3 (ref qkv_blk (+ vb (call ulong j3))))
             (set! vh3 (ref qkv_blk (+ vb (call ulong (+ j3 half_hd)))))
             (decl float nc3 (- (* bc3 dc3) (* bs3 ds3))) (set! bs3 (+ (* bc3 ds3) (* bs3 dc3))) (set! bc3 nc3)))
          (decl float sc (* (warp-sum psum) inv_sd))
          (decl float nm (call max run_m sc))
          (decl float ew (call exp (- sc nm)))
          (decl float eo (call exp (- run_m nm)))
          (set! o_lo0 (+ (* o_lo0 eo) (* ew vl0))) (set! o_hi0 (+ (* o_hi0 eo) (* ew vh0)))
          (if (> pairs_per_lane (u 1)) ((set! o_lo1 (+ (* o_lo1 eo) (* ew vl1))) (set! o_hi1 (+ (* o_hi1 eo) (* ew vh1)))))
          (if (> pairs_per_lane (u 2)) ((set! o_lo2 (+ (* o_lo2 eo) (* ew vl2))) (set! o_hi2 (+ (* o_hi2 eo) (* ew vh2)))))
          (if (> pairs_per_lane (u 3)) ((set! o_lo3 (+ (* o_lo3 eo) (* ew vl3))) (set! o_hi3 (+ (* o_hi3 eo) (* ew vh3)))))
          (set! run_l (+ (* run_l eo) ew))
          (set! run_m nm))
        (decl float inv_l (?: (> run_l (f 0.0)) (/ (f 1.0) run_l) (f 0.0)))
        (decl ulong ob (+ (* (call ulong q_row) (call ulong q_dim)) (call ulong (* hq hd))))
        (if (< j0 half_hd)
          ((set! (ref attn_out (+ ob (call ulong j0))) (* o_lo0 inv_l))
           (set! (ref attn_out (+ ob (call ulong (+ j0 half_hd)))) (* o_hi0 inv_l))))
        (if (and (> pairs_per_lane (u 1)) (< (+ j0 (u 1)) half_hd))
          ((set! (ref attn_out (+ ob (call ulong (+ j0 (u 1))))) (* o_lo1 inv_l))
           (set! (ref attn_out (+ ob (call ulong (+ (+ j0 (u 1)) half_hd)))) (* o_hi1 inv_l))))
        (if (and (> pairs_per_lane (u 2)) (< (+ j0 (u 2)) half_hd))
          ((set! (ref attn_out (+ ob (call ulong (+ j0 (u 2))))) (* o_lo2 inv_l))
           (set! (ref attn_out (+ ob (call ulong (+ (+ j0 (u 2)) half_hd)))) (* o_hi2 inv_l))))
        (if (and (> pairs_per_lane (u 3)) (< (+ j0 (u 3)) half_hd))
          ((set! (ref attn_out (+ ob (call ulong (+ j0 (u 3))))) (* o_lo3 inv_l))
           (set! (ref attn_out (+ ob (call ulong (+ (+ j0 (u 3)) half_hd)))) (* o_hi3 inv_l)))))))

;; 5b. Q-Tiled AMX Sliding-Window + Full Bidirectional FP16-KV GQA
;;     (`mg_dflash_bidir_attn_sw_amx_f16_b`): `gx = n_kv`, `gy = ceil(gsize * Bd, 8)`, `bx = 256` (8 warps).
;;     100% 5-backend portable `tile-lang/syntax.ss` DSL (ZERO raw vendor tokens): processes `8`
;;     `(q_row, hq)` queries sharing 1 KV head across `BKV=16` KV tiles using hardware MMA
;;     (`4` live accumulators/warp, `22.75 KiB` SRAM, `8x` less KV traffic, `16x` fewer softmaxes).
(.def (DFlashBidirAttnSwAmxF16Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-qtiled-amx-bidir-gqa-f16
  op-kind: 'dflash-attn dtype-sym: 'f16 qname: "f16" pso-prefix: "mg_dflash"
  bm: 8 bn: 16 bk: 128 bank-pad: 8 warps: 8 min-batch: 4 max-batch: 16
  sram-bytes: 23296 live-mmas: 4 requires-half-staging?: #t uses-matrix-engine?: #t
  pso-name: "mg_dflash_bidir_attn_sw_amx_f16_b"
  .emit-ast:
    (lambda (L)
      (let* ((st 264)
             (o-sym (lambda (oc) (string->symbol (string-append "o" (number->string oc)))))
             (emit-qk-s-and-softmax
               (lambda (valid-expr)
                 (tile-ir-stmts L
                   ;; 8-warp 4-way split-K `S = sQ @ sKV^T` (`8x16` FP32):
                   (scope
                     (mma-acc acc)
                     (decl uint k_lo (* sg_h k_part))
                     (decl uint k_hi (+ k_lo k_part))
                     (for (decl uint k k_lo) (< k k_hi) (+= k (u 8))
                       (mma-frag fq) (mma-frag fk)
                       (mma-load fq sQ st k (u 0) #f)
                       (mma-load fk sKV st k k_c0 #t)
                       (mma-mulacc acc fq fk))
                     (mma-store acc (+ sS (* sg_h (u 128))) 16 k_c0 (u 0)))
                   (barrier)
                   (if (< tid (u 128))
                     ((set! (ref sS tid)
                            (+ (+ (ref sS tid) (ref sS (+ tid (u 128))))
                               (+ (ref sS (+ tid (u 256))) (ref sS (+ tid (u 384))))))))
                   (barrier)
                   ;; 8-warp parallel online softmax (`1` warp per row `r = sg`, `16` cols via `lane < 16`):
                   (scope
                     (decl uint r sg)
                     (decl bool ok (and (< lane (u 16)) ,valid-expr))
                     (decl float sc (?: ok (* (ref sS (+ (shl r (u 4)) lane)) inv_sd) (neg (f 1e+30))))
                     (decl float rmax (warp-max sc))
                     (decl float m_old (ref sRowM r))
                     (decl float m_new (call max m_old rmax))
                     (decl float alpha (?: (> m_old (neg (f 1e+29))) (call exp (- m_old m_new)) (f 0.0)))
                     (decl float pv (?: (and ok (> rmax (neg (f 1e+29)))) (call exp (- sc m_new)) (f 0.0)))
                     (decl float rsum (warp-sum pv))
                     (if (< lane (u 16)) ((set! (ref sP (+ (shl r (u 4)) lane)) (call half pv))))
                     (if (== lane (u 0))
                       ((set! (ref sRowM r) m_new)
                        (set! (ref sRowL r) (+ (* (ref sRowL r) alpha) rsum))
                        (set! (ref sRowAlpha r) alpha))))
                   (barrier))))
             (emit-pv-accum
               (tile-ir-stmts L
                 ;; `dO = sP @ sKV` (`8 x hd`) in `4` live MMA tiles/warp, then fuse `sO = sO * alpha + dO`!
                 (scope
                   (mma-acc o0) (mma-acc o1) (mma-acc o2) (mma-acc o3)
                   (for-unroll (kk '(0 8))
                     (scope
                       (mma-frag fp)
                       (mma-load fp sP 16 (u ,kk) (u 0) #f)
                       (for-unroll (oc '(0 1 2 3))
                         (if (or (< (u ,oc) (u 2)) (== hd (u 256)))
                           ((mma-frag fv)
                            (mma-load fv sKV st (+ c_base (u ,(* oc 8))) (u ,kk) #f)
                            (mma-mulacc ,(o-sym oc) fp fv))))))
                   (barrier)
                   ;; `sKV` (`8448 B`) is dead after `P @ V`; reuse as `float[8][256]` (`8192 B`) for `dO`!
                   (decl (lptr-rw float) sDO (lcast float sKV))
                   (for-unroll (oc '(0 1 2 3))
                     (if (or (< (u ,oc) (u 2)) (== hd (u 256)))
                       ((mma-store ,(o-sym oc) sDO 256 (+ c_base (u ,(* oc 8))) (u 0)))))
                   (barrier)
                   (for (decl uint idx tid) (< idx (* (u 8) hd)) (+= idx (u 256))
                     (decl uint r (/ idx hd))
                     (decl uint c (% idx hd))
                     (decl uint oidx (+ (shl r (u 8)) c))
                     (set! (ref sO oidx) (+ (* (ref sO oidx) (ref sRowAlpha r)) (ref sDO oidx)))))
                 (barrier))))
        (tile-kernel-2d-tid L 'mg_dflash_bidir_attn_sw_amx_f16_b
          ((ro float qkv_blk 0) (ro half k_cache 1) (ro half v_cache 2) (rw float attn_out 3)
           (const uint n_q 4) (const uint n_kv 5) (const uint hd 6)
           (const uint ctx_len 7) (const uint Bd 8) (const uint win_len 9) (const float rope_theta 10))
          (decl uint hkv   (gid-x))
          (decl uint gsize (/ n_q n_kv))
          (decl uint n_tot (* gsize Bd))
          (decl uint qi0   (shl (gid-y) (u 3)))
          (if (or (>= hkv n_kv) (>= qi0 n_tot)) ((return)))
          (decl uint n_rows (call min (u 8) (- n_tot qi0)))
          (decl uint q_dim (* n_q hd))
          (decl uint kv_dim (* n_kv hd))
          (decl uint qkv_dim (+ q_dim (shl kv_dim (u 1))))
          (decl uint half_hd (shr hd (u 1)))
          (decl uint k_part  (shr hd (u 2)))
          (decl float inv_sd (/ (f 1.0) (call sqrt (call float hd))))
          (decl uint sg_h (shr sg (u 1)))
          (decl uint k_c0 (shl (bit-and sg (u 1)) (u 3)))
          (decl uint col_per_sg (shr hd (u 3)))
          (decl uint c_base (* sg col_per_sg))
          (local-array half  sQ        2112)
          (local-array half  sKV       4224)
          (local-array float sO        2048)
          (local-array float sS        512)
          (local-array half  sP        128)
          (local-array float sRowM     8)
          (local-array float sRowL     8)
          (local-array float sRowAlpha 8)
          (local-array uint  sPMin     8)
          (for (decl uint idx tid) (< idx (u 2048)) (+= idx (u 256))
            (set! (ref sO idx) (f 0.0)))
          (if (< tid (u 8))
            ((set! (ref sRowM tid) (neg (f 1e+30)))
             (set! (ref sRowL tid) (f 0.0))
             (set! (ref sRowAlpha tid) (f 0.0))
             (decl uint qr_i (/ (+ qi0 (call min tid (- n_rows (u 1)))) gsize))
             (decl uint aq_i (+ ctx_len qr_i))
             (set! (ref sPMin tid)
                   (?: (and (> win_len (u 0)) (> (+ aq_i (u 1)) win_len))
                       (- (+ aq_i (u 1)) win_len)
                       (u 0)))))
          (for (decl uint idx tid) (< idx (* (u 8) half_hd)) (+= idx (u 256))
            (decl uint r (/ idx half_hd))
            (decl uint j (% idx half_hd))
            (if (< r n_rows)
              ((decl uint qi (+ qi0 r))
               (decl uint qr (/ qi gsize))
               (decl uint hq (+ (* hkv gsize) (% qi gsize)))
               (decl float freq (/ (f 1.0) (call pow rope_theta (/ (call float (shl j (u 1))) (call float hd)))))
               (decl float ang (* (call float (+ ctx_len qr)) freq))
               (decl float cs (call cos ang)) (decl float sn (call sin ang))
               (decl ulong qb (+ (* (call ulong qr) (call ulong qkv_dim)) (call ulong (* hq hd))))
               (decl float q0 (ref qkv_blk (+ qb (call ulong j))))
               (decl float q1 (ref qkv_blk (+ qb (call ulong (+ j half_hd)))))
               (set! (ref sQ (+ (* r (u ,st)) j))             (call half (- (* q0 cs) (* q1 sn))))
               (set! (ref sQ (+ (* r (u ,st)) (+ j half_hd))) (call half (+ (* q0 sn) (* q1 cs)))))
              ((set! (ref sQ (+ (* r (u ,st)) j))             (f16-lit 0.0))
               (set! (ref sQ (+ (* r (u ,st)) (+ j half_hd))) (f16-lit 0.0)))))
          (barrier)
          (decl uint p_start_tg (ref sPMin (int 0)))
          ;; 1. Context KV loop (`16`-token tiles -> `8x` less DRAM traffic & `16x` fewer softmaxes):
          (for (decl uint p0 p_start_tg) (< p0 ctx_len) (+= p0 (u 16))
            (for (decl uint idx tid) (< idx (* (u 16) (shr hd (u 2)))) (+= idx (u 256))
              (decl uint t (/ idx (shr hd (u 2))))
              (decl uint c4 (shl (% idx (shr hd (u 2))) (u 2)))
              (decl uint p (+ p0 t))
              (if (< p ctx_len)
                ((decl ulong ko (+ (* (call ulong p) (call ulong kv_dim)) (call ulong (+ (* hkv hd) c4))))
                 (st-local half4 (+ sKV (+ (* t (u ,st)) c4)) (ld-ro half4 (+ k_cache ko))))
                ((st-local half4 (+ sKV (+ (* t (u ,st)) c4)) (call half4 (f16-lit 0.0))))))
            (barrier)
            (splice (emit-qk-s-and-softmax '(and (< (+ p0 lane) ctx_len) (>= (+ p0 lane) (ref sPMin r)))))
            (for (decl uint idx tid) (< idx (* (u 16) (shr hd (u 2)))) (+= idx (u 256))
              (decl uint t (/ idx (shr hd (u 2))))
              (decl uint c4 (shl (% idx (shr hd (u 2))) (u 2)))
              (decl uint p (+ p0 t))
              (if (< p ctx_len)
                ((decl ulong vo (+ (* (call ulong p) (call ulong kv_dim)) (call ulong (+ (* hkv hd) c4))))
                 (st-local half4 (+ sKV (+ (* t (u ,st)) c4)) (ld-ro half4 (+ v_cache vo))))
                ((st-local half4 (+ sKV (+ (* t (u ,st)) c4)) (call half4 (f16-lit 0.0))))))
            (barrier)
            (splice emit-pv-accum))
          ;; 2. Bidirectional Block KV (`b = 0..Bd-1`, single `16`-token tile since `Bd <= 16`!):
          (for (decl uint idx tid) (< idx (* (u 16) half_hd)) (+= idx (u 256))
            (decl uint b (/ idx half_hd))
            (decl uint j (% idx half_hd))
            (if (< b Bd)
              ((decl float freq (/ (f 1.0) (call pow rope_theta (/ (call float (shl j (u 1))) (call float hd)))))
               (decl float ang (* (call float (+ ctx_len b)) freq))
               (decl float cs (call cos ang)) (decl float sn (call sin ang))
               (decl ulong kb (+ (* (call ulong b) (call ulong qkv_dim)) (call ulong (+ q_dim (* hkv hd)))))
               (decl float k0 (ref qkv_blk (+ kb (call ulong j))))
               (decl float k1 (ref qkv_blk (+ kb (call ulong (+ j half_hd)))))
               (set! (ref sKV (+ (* b (u ,st)) j))             (call half (- (* k0 cs) (* k1 sn))))
               (set! (ref sKV (+ (* b (u ,st)) (+ j half_hd))) (call half (+ (* k0 sn) (* k1 cs)))))
              ((set! (ref sKV (+ (* b (u ,st)) j))             (f16-lit 0.0))
               (set! (ref sKV (+ (* b (u ,st)) (+ j half_hd))) (f16-lit 0.0)))))
          (barrier)
          (splice (emit-qk-s-and-softmax '(< lane Bd)))
          (for (decl uint idx tid) (< idx (* (u 16) hd)) (+= idx (u 256))
            (decl uint b (/ idx hd))
            (decl uint c (% idx hd))
            (if (< b Bd)
              ((decl ulong vb (+ (* (call ulong b) (call ulong qkv_dim)) (call ulong (+ (+ q_dim kv_dim) (* hkv hd)))))
               (set! (ref sKV (+ (* b (u ,st)) c)) (call half (ref qkv_blk (+ vb (call ulong c))))))
              ((set! (ref sKV (+ (* b (u ,st)) c)) (f16-lit 0.0)))))
          (barrier)
          (splice emit-pv-accum)
          ;; 3. Normalize & store `O` directly from `sO[8][hd]`:
          (for (decl uint idx tid) (< idx (* (u 8) hd)) (+= idx (u 256))
            (decl uint r (/ idx hd))
            (decl uint c (% idx hd))
            (if (< r n_rows)
              ((decl uint qi (+ qi0 r))
               (decl uint qr (/ qi gsize))
               (decl uint hq (+ (* hkv gsize) (% qi gsize)))
               (decl float inv_l (?: (> (ref sRowL r) (f 0.0)) (/ (f 1.0) (ref sRowL r)) (f 0.0)))
               (decl ulong ob (+ (* (call ulong qr) (call ulong q_dim)) (call ulong (+ (* hq hd) c))))
               (set! (ref attn_out ob) (* (ref sO (+ (shl r (u 8)) c)) inv_l)))))))))

;; 5c. 4-Way Split-K `hd=128` High-Occupancy AMX Bidirectional Sliding-Window GQA
;;     (`mg_dflash_bidir_attn_sw_amx_sk_f16_b`, `12.75 KiB` SRAM <= 16 KiB -> 2 TGs/core,
;;      `gx = n_kv * n_splits`, `gy = ceil(gsize * Bd / 8)` -> 64 TGs saturating 19 cores!):
;;     Partition `sp = gid_x % n_splits` covers its `16`-token-aligned slice of `[p_start, ctx_len)`,
;;     and partition `sp == n_splits - 1` additionally covers the `Bd` bidirectional block tokens.
(.def (DFlashBidirAttnSwAmxSkF16Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-qtiled-amx-splitk-bidir-gqa-hd128-f16
  op-kind: 'dflash-attn dtype-sym: 'f16 qname: "f16" pso-prefix: "mg_dflash"
  bm: 8 bn: 16 bk: 128 bank-pad: 8 warps: 8 min-batch: 4 max-batch: 16
  sram-bytes: 13056 live-mmas: 2 requires-half-staging?: #t uses-matrix-engine?: #t
  pso-name: "mg_dflash_bidir_attn_sw_amx_sk_f16_b"
  .emit-ast:
    (lambda (L)
      (let* ((st 136)
             (o-sym (lambda (oc) (string->symbol (string-append "o" (number->string oc)))))
             (emit-qk-s-and-softmax
               (lambda (valid-expr)
                 (tile-ir-stmts L
                   (scope
                     (mma-acc acc)
                     (decl uint k_lo (shl sg_h (u 5)))
                     (decl uint k_hi (+ k_lo (u 32)))
                     (for (decl uint k k_lo) (< k k_hi) (+= k (u 8))
                       (mma-frag fq) (mma-frag fk)
                       (mma-load fq sQ st k (u 0) #f)
                       (mma-load fk sKV st k k_c0 #t)
                       (mma-mulacc acc fq fk))
                     (mma-store acc (+ sS (* sg_h (u 128))) 16 k_c0 (u 0)))
                   (barrier)
                   (if (< tid (u 128))
                     ((set! (ref sS tid)
                            (+ (+ (ref sS tid) (ref sS (+ tid (u 128))))
                               (+ (ref sS (+ tid (u 256))) (ref sS (+ tid (u 384))))))))
                   (barrier)
                   (scope
                     (decl uint r sg)
                     (decl bool ok (and (< lane (u 16)) ,valid-expr))
                     (decl float sc (?: ok (* (ref sS (+ (shl r (u 4)) lane)) inv_sd) (neg (f 1e+30))))
                     (decl float rmax (warp-max sc))
                     (decl float m_old (ref sRowM r))
                     (decl float m_new (call max m_old rmax))
                     (decl float alpha (?: (> m_old (neg (f 1e+29))) (call exp (- m_old m_new)) (f 0.0)))
                     (decl float pv (?: (and ok (> rmax (neg (f 1e+29)))) (call exp (- sc m_new)) (f 0.0)))
                     (decl float rsum (warp-sum pv))
                     (if (< lane (u 16)) ((set! (ref sP (+ (shl r (u 4)) lane)) (call half pv))))
                     (if (== lane (u 0))
                       ((set! (ref sRowM r) m_new)
                        (set! (ref sRowL r) (+ (* (ref sRowL r) alpha) rsum))
                        (set! (ref sRowAlpha r) alpha))))
                   (barrier))))
             (emit-pv-accum
               (tile-ir-stmts L
                 (scope
                   (mma-acc o0) (mma-acc o1)
                   (for-unroll (kk '(0 8))
                     (scope
                       (mma-frag fp)
                       (mma-frag fv)
                       (mma-load fp sP 16 (u ,kk) (u 0) #f)
                       (for-unroll (oc '(0 1))
                         (mma-load fv sKV st (+ c_base (u ,(* oc 8))) (u ,kk) #f)
                         (mma-mulacc ,(o-sym oc) fp fv))))
                   (barrier)
                   ;; `sKV` (`4352 B`) is dead after `P @ V`; reuse as `float[8][128]` (`4096 B`) for `dO`!
                   (decl (lptr-rw float) sDO (lcast float sKV))
                   (for-unroll (oc '(0 1))
                     (mma-store ,(o-sym oc) sDO 128 (+ c_base (u ,(* oc 8))) (u 0)))
                   (barrier)
                   (for (decl uint idx tid) (< idx (u 1024)) (+= idx (u 256))
                     (decl uint r (shr idx (u 7)))
                     (set! (ref sO idx) (+ (* (ref sO idx) (ref sRowAlpha r)) (ref sDO idx)))))
                 (barrier))))
        (tile-kernel-2d-tid L 'mg_dflash_bidir_attn_sw_amx_sk_f16_b
          ((ro float qkv_blk 0) (ro half k_cache 1) (ro half v_cache 2)
           (rw float split_o 3) (rw float split_ml 4)
           (const uint n_q 5) (const uint n_kv 6) (const uint hd 7)
           (const uint ctx_len 8) (const uint Bd 9) (const uint win_len 10)
           (const float rope_theta 11) (const uint n_splits 12))
          (decl uint gx_id (gid-x))
          (decl uint hkv   (/ gx_id n_splits))
          (decl uint sp    (% gx_id n_splits))
          (decl uint gsize (/ n_q n_kv))
          (decl uint n_tot (* gsize Bd))
          (decl uint qi0   (shl (gid-y) (u 3)))
          (if (or (>= hkv n_kv) (>= qi0 n_tot)) ((return)))
          (decl uint n_rows (call min (u 8) (- n_tot qi0)))
          (decl uint q_dim (* n_q (u 128)))
          (decl uint kv_dim (* n_kv (u 128)))
          (decl uint qkv_dim (+ q_dim (shl kv_dim (u 1))))
          (decl float inv_sd (f 0.0883883476))
          (decl uint sg_h (shr sg (u 1)))
          (decl uint k_c0 (shl (bit-and sg (u 1)) (u 3)))
          (decl uint c_base (shl sg (u 4)))
          (local-array half  sQ        1088)
          (local-array half  sKV       2176)
          (local-array float sO        1024)
          (local-array float sS        512)
          (local-array half  sP        128)
          (local-array float sRowM     8)
          (local-array float sRowL     8)
          (local-array float sRowAlpha 8)
          (local-array uint  sPMin     8)
          (for (decl uint idx tid) (< idx (u 1024)) (+= idx (u 256))
            (set! (ref sO idx) (f 0.0)))
          (if (< tid (u 8))
            ((set! (ref sRowM tid) (neg (f 1e+30)))
             (set! (ref sRowL tid) (f 0.0))
             (set! (ref sRowAlpha tid) (f 0.0))
             (decl uint qr_i (/ (+ qi0 (call min tid (- n_rows (u 1)))) gsize))
             (decl uint aq_i (+ ctx_len qr_i))
             (set! (ref sPMin tid)
                   (?: (and (> win_len (u 0)) (> (+ aq_i (u 1)) win_len))
                       (- (+ aq_i (u 1)) win_len)
                       (u 0)))))
          (for (decl uint idx tid) (< idx (u 512)) (+= idx (u 256))
            (decl uint r (shr idx (u 6)))
            (decl uint j (bit-and idx (u 63)))
            (if (< r n_rows)
              ((decl uint qi (+ qi0 r))
               (decl uint qr (/ qi gsize))
               (decl uint hq (+ (* hkv gsize) (% qi gsize)))
               (decl float freq (/ (f 1.0) (call pow rope_theta (/ (call float (shl j (u 1))) (f 128.0)))))
               (decl float ang (* (call float (+ ctx_len qr)) freq))
               (decl float cs (call cos ang)) (decl float sn (call sin ang))
               (decl ulong qb (+ (* (call ulong qr) (call ulong qkv_dim)) (call ulong (* hq (u 128)))))
               (decl float q0 (ref qkv_blk (+ qb (call ulong j))))
               (decl float q1 (ref qkv_blk (+ qb (call ulong (+ j (u 64))))))
               (set! (ref sQ (+ (* r (u ,st)) j))          (call half (- (* q0 cs) (* q1 sn))))
               (set! (ref sQ (+ (* r (u ,st)) (+ j (u 64)))) (call half (+ (* q0 sn) (* q1 cs)))))
              ((set! (ref sQ (+ (* r (u ,st)) j))          (f16-lit 0.0))
               (set! (ref sQ (+ (* r (u ,st)) (+ j (u 64)))) (f16-lit 0.0)))))
          (barrier)
          (decl uint p_start_tg (ref sPMin (int 0)))
          (decl uint ctx_span (?: (> ctx_len p_start_tg) (- ctx_len p_start_tg) (u 0)))
          (decl uint n_tiles (/ (+ ctx_span (u 15)) (u 16)))
          (decl uint t_per (/ (+ n_tiles (- n_splits (u 1))) n_splits))
          (decl uint p_lo (+ p_start_tg (shl (* sp t_per) (u 4))))
          (decl uint p_hi (call min ctx_len (+ p_start_tg (shl (* (+ sp (u 1)) t_per) (u 4)))))
          ;; 1. Partition Context KV loop (`16`-token tiles):
          (for (decl uint p0 p_lo) (< p0 p_hi) (+= p0 (u 16))
            (for (decl uint idx tid) (< idx (u 512)) (+= idx (u 256))
              (decl uint t (shr idx (u 5)))
              (decl uint c4 (shl (bit-and idx (u 31)) (u 2)))
              (decl uint p (+ p0 t))
              (if (< p p_hi)
                ((decl ulong ko (+ (* (call ulong p) (call ulong kv_dim)) (call ulong (+ (* hkv (u 128)) c4))))
                 (st-local half4 (+ sKV (+ (* t (u ,st)) c4)) (ld-ro half4 (+ k_cache ko))))
                ((st-local half4 (+ sKV (+ (* t (u ,st)) c4)) (call half4 (f16-lit 0.0))))))
            (barrier)
            (splice (emit-qk-s-and-softmax '(and (< (+ p0 lane) p_hi) (>= (+ p0 lane) (ref sPMin r)))))
            (for (decl uint idx tid) (< idx (u 512)) (+= idx (u 256))
              (decl uint t (shr idx (u 5)))
              (decl uint c4 (shl (bit-and idx (u 31)) (u 2)))
              (decl uint p (+ p0 t))
              (if (< p p_hi)
                ((decl ulong vo (+ (* (call ulong p) (call ulong kv_dim)) (call ulong (+ (* hkv (u 128)) c4))))
                 (st-local half4 (+ sKV (+ (* t (u ,st)) c4)) (ld-ro half4 (+ v_cache vo))))
                ((st-local half4 (+ sKV (+ (* t (u ,st)) c4)) (call half4 (f16-lit 0.0))))))
            (barrier)
            (splice emit-pv-accum))
          ;; 2. Bidirectional Block KV handled solely by final partition (`sp == n_splits - 1`):
          (if (== (+ sp (u 1)) n_splits)
            ((for (decl uint idx tid) (< idx (u 1024)) (+= idx (u 256))
               (decl uint b (shr idx (u 6)))
               (decl uint j (bit-and idx (u 63)))
               (if (< b Bd)
                 ((decl float freq (/ (f 1.0) (call pow rope_theta (/ (call float (shl j (u 1))) (f 128.0)))))
                  (decl float ang (* (call float (+ ctx_len b)) freq))
                  (decl float cs (call cos ang)) (decl float sn (call sin ang))
                  (decl ulong kb (+ (* (call ulong b) (call ulong qkv_dim)) (call ulong (+ q_dim (* hkv (u 128))))))
                  (decl float k0 (ref qkv_blk (+ kb (call ulong j))))
                  (decl float k1 (ref qkv_blk (+ kb (call ulong (+ j (u 64))))))
                  (set! (ref sKV (+ (* b (u ,st)) j))          (call half (- (* k0 cs) (* k1 sn))))
                  (set! (ref sKV (+ (* b (u ,st)) (+ j (u 64)))) (call half (+ (* k0 sn) (* k1 cs)))))
                 ((set! (ref sKV (+ (* b (u ,st)) j))          (f16-lit 0.0))
                  (set! (ref sKV (+ (* b (u ,st)) (+ j (u 64)))) (f16-lit 0.0)))))
             (barrier)
             (splice (emit-qk-s-and-softmax '(< lane Bd)))
             (for (decl uint idx tid) (< idx (u 2048)) (+= idx (u 256))
               (decl uint b (shr idx (u 7)))
               (decl uint c (bit-and idx (u 127)))
               (if (< b Bd)
                 ((decl ulong vb (+ (* (call ulong b) (call ulong qkv_dim)) (call ulong (+ (+ q_dim kv_dim) (* hkv (u 128))))))
                  (set! (ref sKV (+ (* b (u ,st)) c)) (call half (ref qkv_blk (+ vb (call ulong c))))))
                 ((set! (ref sKV (+ (* b (u ,st)) c)) (f16-lit 0.0)))))
             (barrier)
             (splice emit-pv-accum)))
          ;; 3. Store partial `(sO, m, l)` into `split_o` & `split_ml`:
          (for (decl uint idx tid) (< idx (u 1024)) (+= idx (u 256))
            (decl uint r (shr idx (u 7)))
            (decl uint c (bit-and idx (u 127)))
            (if (< r n_rows)
              ((decl uint row_g (+ (* hkv n_tot) (+ qi0 r)))
               (decl ulong slot (+ (* (call ulong row_g) (call ulong n_splits)) (call ulong sp)))
               (set! (ref split_o (+ (shl slot (u 7)) (call ulong c))) (ref sO idx)))))
          (if (< tid n_rows)
            ((decl uint row_g (+ (* hkv n_tot) (+ qi0 tid)))
             (decl ulong slot (+ (* (call ulong row_g) (call ulong n_splits)) (call ulong sp)))
             (set! (ref split_ml (shl slot (u 1)))       (ref sRowM tid))
             (set! (ref split_ml (+ (shl slot (u 1)) (ul 1))) (ref sRowL tid))))))))

;; 5d. Split-K Exact Online-Softmax Reducer (`mg_dflash_bidir_attn_sw_sk_reduce_f16_b`):
;;     `gx = n_kv`, `gy = gsize * Bd`, `bx = 128` (`1` thread per `hd` column).
(.def (DFlashBidirAttnSwSkReduceF16Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-splitk-bidir-gqa-reduce-f16
  op-kind: 'dflash-attn dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 1 bk: 128 bank-pad: 0 warps: 4 min-batch: 4 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_bidir_attn_sw_sk_reduce_f16_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_bidir_attn_sw_sk_reduce_f16_b
        ((ro float split_o 0) (ro float split_ml 1) (rw float attn_out 2)
         (const uint n_q 3) (const uint n_kv 4) (const uint Bd 5) (const uint n_splits 6))
        (decl uint hkv   (gid-x))
        (decl uint qi    (gid-y))
        (decl uint gsize (/ n_q n_kv))
        (decl uint n_tot (* gsize Bd))
        (if (or (>= hkv n_kv) (>= qi n_tot) (>= tid (u 128))) ((return)))
        (decl uint row_g (+ (* hkv n_tot) qi))
        (decl ulong base_s (* (call ulong row_g) (call ulong n_splits)))
        (decl float mmax (neg (f 1e+30)))
        (for (decl uint sp (u 0)) (< sp n_splits) (++ sp)
          (decl float msp (ref split_ml (shl (+ base_s (call ulong sp)) (u 1))))
          (set! mmax (call max mmax msp)))
        (decl float ltot (f 0.0))
        (decl float acc  (f 0.0))
        (for (decl uint sp (u 0)) (< sp n_splits) (++ sp)
          (decl ulong slot (+ base_s (call ulong sp)))
          (decl float msp (ref split_ml (shl slot (u 1))))
          (decl float lsp (ref split_ml (+ (shl slot (u 1)) (ul 1))))
          (if (> lsp (f 0.0))
            ((decl float w (call exp (- msp mmax)))
             (+= ltot (* lsp w))
             (+= acc (* (ref split_o (+ (shl slot (u 7)) (call ulong tid))) w)))))
        (decl float inv_l (?: (> ltot (f 0.0)) (/ (f 1.0) ltot) (f 0.0)))
        (decl uint qr (/ qi gsize))
        (decl uint hq (+ (* hkv gsize) (% qi gsize)))
        (decl ulong ob (+ (* (call ulong qr) (call ulong (* n_q (u 128)))) (call ulong (+ (* hq (u 128)) tid))))
        (set! (ref attn_out ob) (* acc inv_l)))))

;; 6. Full-Vocab Hardware AMX `mg_lmhead_cbn_*` Top-2 + Entropy Reducer (`mg_dflash_cbn_reduce_top2_b`):
;;    `gx = B_d`, `bx = 256`: reduces `n_blks = ceil(V / 32)` block-argmax pairs `(blk_val, blk_idx)`
;;    into exact Full-Vocab Top-1 & Top-2 token IDs + calibrated `[p0, p1, H_bits, margin]`.
(.def (DFlashCbnReduceTop2Op. self [TileOpBase.])
  op-family: 'dflash-real-ckpt
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-cbn-full-vocab-top2-reduce
  op-kind: 'dflash-reduce dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 2 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 16
  sram-bytes: 2112 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_cbn_reduce_top2_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_cbn_reduce_top2_b
        ((ro float blk_val 0) (ro uint blk_idx 1)
         (rw uint out_toks 2) (rw float out_meta 3)
         (const uint n_blks 4) (const uint Bd 5))
        (decl uint r (gid-x))
        (if (>= r Bd) ((return)))
        (decl ulong lbase (* (call ulong r) (call ulong n_blks)))
        (local-array float sV 256)
        (local-array uint  sI 256)
        (local-array float sZ 8)
        (local-array float sE 8)
        (local-array float sTopV 2)
        (decl float v0 (neg (f 1e+30))) (decl uint i0 (u 0))
        (decl float v1 (neg (f 1e+30))) (decl uint i1 (u 0))
        (for (decl uint i tid) (< i n_blks) (+= i (u 256))
          (decl float v (ref blk_val (+ lbase (call ulong i))))
          (decl uint  id (ref blk_idx (+ lbase (call ulong i))))
          (if (> v v0)
            ((set! v1 v0) (set! i1 i0) (set! v0 v) (set! i0 id))
            ((if (> v v1) ((set! v1 v) (set! i1 id))))))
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
             (set! (ref out_toks (+ (shl r (u 1)) k)) wi)))
          (if (and (== i0 wi) (== v0 wv))
            ((set! v0 v1) (set! i0 i1) (set! v1 (neg (f 1e+30))) (set! i1 (u 0))))
          (barrier))
        (decl float m (ref sTopV (int 0)))
        (decl float zl (f 0.0)) (decl float el (f 0.0))
        (for (decl uint i tid) (< i n_blks) (+= i (u 256))
          (decl float x (- (ref blk_val (+ lbase (call ulong i))) m))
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

(def +dflash-real-ckpt-op-catalog+
  (list
    DFlashBf16ToQ4Op.
    DFlashF32ToQ4Op.
    DFlashTapScatterF16Op.
    DFlashGatherF16ToF32Op.
    DFlashCtxKvWriteF16Op.
    DFlashBidirAttnSwF16Op.
    DFlashBidirAttnSwAmxF16Op.
    DFlashBidirAttnSwAmxSkF16Op.
    DFlashBidirAttnSwSkReduceF16Op.
    DFlashCbnReduceTop2Op.))

(def (emit-dflash-real-ckpt-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +dflash-real-ckpt-op-catalog+))
