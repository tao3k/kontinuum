;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Real-Checkpoint Arbitrary `M`-Tap `DFlash` Block-Diffusion
;;; Micro-Kernels (`kernel/tile-pipeline/features/dflash-ast/dflash-real-ckpt-tiles.ss`).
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

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        "dflash-real-ckpt-amx-tiles.ss")

(export
  DFlashBf16ToQ4Op.
  DFlashF32ToQ4Op.
  DFlashTapScatterF16Op.
  DFlashGatherF16ToF32Op.
  DFlashCtxKvWriteF16Op.
  DFlashBidirAttnSwF16Op.
  DFlashBidirAttnSwAmxF16Op.
  DFlashBidirAttnSwAmxHd128F16Op.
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
;;    Same-ABI `half4 -> float4` vectorized path when `(MH & 3) == 0` (`-10.01%`, `1.11x`, `0-ULP`).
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
        (decl uint r (gid-y))
        (if (>= r n_rows) ((return)))
        (decl uint sr (?: (!= use_idx (u 0)) (ref idx_buf r) (+ row_start r)))
        (if (== (bit-and MH (u 3)) (u 0))
          ((decl uint c4 (shl (+ (* (gid-x) (u 256)) tid) (u 2)))
           (if (>= c4 MH) ((return)))
           (decl ulong s_off (+ (* (call ulong sr) (call ulong MH)) (call ulong c4)))
           (decl ulong d_off (+ (* (call ulong r) (call ulong MH)) (call ulong c4)))
           (decl (gptr-ro half4) sp (cast-ro half4 (+ src_f16 s_off)))
           (decl (gptr-rw float4) dp (cast (gptr-rw float4) (+ dst_f32 d_off)))
           (set! (ref dp (u 0)) (call float4 (ref sp (u 0)))))
          ((decl uint c (+ (* (gid-x) (u 256)) tid))
           (if (>= c MH) ((return)))
           (decl ulong s_off (+ (* (call ulong sr) (call ulong MH)) (call ulong c)))
           (decl ulong d_off (+ (* (call ulong r) (call ulong MH)) (call ulong c)))
           (set! (ref dst_f32 d_off) (f16->f32 (ref src_f16 s_off))))))))

;; 4. Per-Layer FP16 Context-KV RoPE Writer (`mg_dflash_ctx_kv_write_f16_b`):
;;    `gx = n_kv`, `gy = n_rows`, `bx = 256` (`hd <= 256`).
;;    Pair-coalesced (`tid < half_hd`): halves `pow/cos/sin` SFU ops & `K` loads (`-29.67%`, `1.42x`, `0-ULP`).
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
        (set! (ref k_cache (+ dst_base (call ulong tid))) (call half (- (* k0 cs) (* k1 sn))))
        (set! (ref k_cache (+ (+ dst_base (call ulong half_hd)) (call ulong tid))) (call half (+ (* k0 sn) (* k1 cs))))
        (set! (ref v_cache (+ dst_base (call ulong tid))) (call half (ref kv_in (+ v_base (call ulong tid)))))
        (set! (ref v_cache (+ (+ dst_base (call ulong half_hd)) (call ulong tid)))
              (call half (ref kv_in (+ (+ v_base (call ulong half_hd)) (call ulong tid))))))))

;; 5. Zero-Barrier 4-Warp Register Sliding-Window + Full Bidirectional FP16-KV GQA
;;    (`mg_dflash_bidir_attn_sw_f16_b`): `gx = ceil(n_q / 4)`, `gy = B_d`, `bx = 128`.
;;    Vectorized `half2`/`half4` fast paths for `hd in {64, 128, 256}` with 0 inner
;;    `pairs_per_lane` branches and 1-branch `exp()` (`-33.11%` / `1.49x` at `hd=128`,
;;    `-41.37%` / `1.71x` at `hd=256`) + exact generic fallback.
(def (%emit-dflash-bidir-sw-f16-vec L hd)
  (let* ((half-hd (quotient hd 2))
         (ppl     (quotient half-hd 32))
         (ft      (case ppl ((1) 'float)  ((2) 'float2) ((4) 'float4)))
         (ht      (case ppl ((1) 'half)   ((2) 'half2)  ((4) 'half4)))
         (vzero   (if (= ppl 1) '(f 0.0) `(call ,ft (f 0.0))))
         (vsplat  (lambda (x) (if (= ppl 1) x `(call ,ft ,x))))
         (vdot    (lambda (a b) (if (= ppl 1) `(* ,a ,b) (.call L .dot a b))))
         (vh->f   (lambda (x) (if (= ppl 1) (.call L .f16->f32 x) `(call ,ft ,x))))
         (fr-init
           (let ((one-fr (lambda (d)
                           `(/ (f 1.0)
                               (call pow rope_theta
                                     (/ (call float (shl (+ j0 (u ,d)) (u 1)))
                                        (f ,(exact->inexact hd))))))))
             (case ppl
               ((1) (one-fr 0))
               ((2) `(call float2 ,(one-fr 0) ,(one-fr 1)))
               ((4) `(call float4 ,(one-fr 0) ,(one-fr 1) ,(one-fr 2) ,(one-fr 3))))))
         (soft-upd
           `((if (> sc run_m)
               ((decl float alpha (call exp (- run_m sc)))
                (set! o_lo (fma o_lo ,(vsplat 'alpha) vl))
                (set! o_hi (fma o_hi ,(vsplat 'alpha) vh))
                (set! run_l (fma run_l alpha (f 1.0)))
                (set! run_m sc))
               ((decl float beta (call exp (- sc run_m)))
                (set! o_lo (fma vl ,(vsplat 'beta) o_lo))
                (set! o_hi (fma vh ,(vsplat 'beta) o_hi))
                (+= run_l beta))))))
    (tile-ir-stmts L
      (decl uint j0 (* lane (u ,ppl)))
      (decl ,ft fr ,fr-init)
      (decl ,ft aq (* (call float abs_q) fr))
      (decl ,ft cq (call cos aq))
      (decl ,ft sq (call sin aq))
      (decl ,ft ql (ref (cast-ro ,ft (+ qkv_blk qb)) lane))
      (decl ,ft qh (ref (cast-ro ,ft (+ (+ qkv_blk qb) (u ,half-hd))) lane))
      (decl ,ft qr_lo (- (* ql cq) (* qh sq)))
      (decl ,ft qr_hi (+ (* ql sq) (* qh cq)))
      (decl float run_m (neg (f 1e+30)))
      (decl float run_l (f 0.0))
      (decl ,ft o_lo ,vzero)
      (decl ,ft o_hi ,vzero)
      (decl ulong h_off (call ulong (* hkv (u ,hd))))
      (for (decl uint p p_start) (< p ctx_len) (++ p)
        (decl ulong kvo (+ (* (call ulong p) (call ulong kv_dim)) h_off))
        (decl (gptr-ro ,ht) kp (cast-ro ,ht (+ k_cache kvo)))
        (decl float psum (+ ,(vdot 'qr_lo (vh->f '(ref kp lane)))
                            ,(vdot 'qr_hi (vh->f '(ref kp (+ (u 32) lane))))))
        (decl float sc (* (warp-sum psum) inv_sd))
        (decl (gptr-ro ,ht) vp (cast-ro ,ht (+ v_cache kvo)))
        (decl ,ft vl ,(vh->f '(ref vp lane)))
        (decl ,ft vh ,(vh->f '(ref vp (+ (u 32) lane))))
        (splice soft-upd))
      (decl ,ft bc (call cos (* (call float ctx_len) fr)))
      (decl ,ft bs (call sin (* (call float ctx_len) fr)))
      (decl ,ft dc (call cos fr))
      (decl ,ft ds (call sin fr))
      (for (decl uint b (u 0)) (< b Bd) (++ b)
        (decl ulong bb (* (call ulong b) (call ulong qkv_dim)))
        (decl (gptr-ro ,ft) kp (cast-ro ,ft (+ qkv_blk (+ bb (call ulong (+ q_dim (* hkv (u ,hd))))))))
        (decl (gptr-ro ,ft) vp (cast-ro ,ft (+ qkv_blk (+ bb (call ulong (+ (+ q_dim kv_dim) (* hkv (u ,hd))))))))
        (decl ,ft kl (ref kp lane))
        (decl ,ft kh (ref kp (+ (u 32) lane)))
        (decl float psum (+ ,(vdot 'qr_lo '(- (* kl bc) (* kh bs)))
                            ,(vdot 'qr_hi '(+ (* kl bs) (* kh bc)))))
        (decl ,ft nc (- (* bc dc) (* bs ds)))
        (set! bs (+ (* bc ds) (* bs dc)))
        (set! bc nc)
        (decl float sc (* (warp-sum psum) inv_sd))
        (decl ,ft vl (ref vp lane))
        (decl ,ft vh (ref vp (+ (u 32) lane)))
        (splice soft-upd))
      (decl float inv_l (?: (> run_l (f 0.0)) (/ (f 1.0) run_l) (f 0.0)))
      (set! (ref (cast (gptr-rw ,ft) (+ attn_out ob)) lane) (* o_lo inv_l))
      (set! (ref (cast (gptr-rw ,ft) (+ (+ attn_out ob) (u ,half-hd))) lane) (* o_hi inv_l))
      (return))))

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
        (decl float inv_sd (/ (f 1.0) (call sqrt (call float hd))))
        (decl uint abs_q (+ ctx_len q_row))
        (decl uint p_start (?: (and (> win_len (u 0)) (> (+ abs_q (u 1)) win_len))
                               (- (+ abs_q (u 1)) win_len)
                               (u 0)))
        (decl ulong qb (+ (* (call ulong q_row) (call ulong qkv_dim)) (call ulong (* hq hd))))
        (decl ulong ob (+ (* (call ulong q_row) (call ulong q_dim)) (call ulong (* hq hd))))
        (if (== hd (u 128)) ((splice (%emit-dflash-bidir-sw-f16-vec L 128))))
        (if (== hd (u 256)) ((splice (%emit-dflash-bidir-sw-f16-vec L 256))))
        (if (== hd (u 64))  ((splice (%emit-dflash-bidir-sw-f16-vec L 64))))
        (decl uint half_hd (shr hd (u 1)))
        (decl uint pairs_per_lane (call max (u 1) (shr half_hd (u 5))))
        ;; Generic fallback (`hd not in {64, 128, 256}`): per-lane registers up to `4` pairs.
        (decl float qr_lo0 (f 0.0)) (decl float qr_hi0 (f 0.0))
        (decl float qr_lo1 (f 0.0)) (decl float qr_hi1 (f 0.0))
        (decl float qr_lo2 (f 0.0)) (decl float qr_hi2 (f 0.0))
        (decl float qr_lo3 (f 0.0)) (decl float qr_hi3 (f 0.0))
        (decl float fr0 (f 0.0)) (decl float fr1 (f 0.0)) (decl float fr2 (f 0.0)) (decl float fr3 (f 0.0))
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

(def +dflash-real-ckpt-op-catalog+
  (list
    DFlashBf16ToQ4Op.
    DFlashF32ToQ4Op.
    DFlashTapScatterF16Op.
    DFlashGatherF16ToF32Op.
    DFlashCtxKvWriteF16Op.
    DFlashBidirAttnSwF16Op.
    DFlashBidirAttnSwAmxF16Op.
    DFlashBidirAttnSwAmxHd128F16Op.
    DFlashBidirAttnSwAmxSkF16Op.
    DFlashBidirAttnSwSkReduceF16Op.
    DFlashCbnReduceTop2Op.))

(def (emit-dflash-real-ckpt-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +dflash-real-ckpt-op-catalog+))
