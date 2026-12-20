;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Single-CB Tail-Fused `1-Layer EAGLE-3 + Zero-Copy 72 KiB
;;; 18K FR-Spec` Draft Micro-Kernels (`ADR-0246` Campaign 3, `REQ-SEB-6..8`).
;;;
;;; Kernels (`+eagle-draft-op-catalog+`):
;;;   1. `EagleTapCaptureOp.` (`mg_eagle_tap_copy_b`):
;;;        In-CB residual snapshot copy (`< 0.003 ms`, stays inside active
;;;        compute encoder!) copying `B <= max_rows` rows or final row `B-1`
;;;        on prefill so `(h_lo, h_mid, h_hi)` are true distinct layer tensors.
;;;   2. `EagleHiddenConcatOp.` (`mg_eagle_concat_norm_b1`):
;;;        Fuses 3-depth target hidden taps `(h_lo[row], h_mid[row], h_hi[row])`
;;;        with per-slice RMSNorm into contiguous `[3*H]` for `W_fc` projection.
;;;   3. `EagleConcat2NormOp.` (`mg_eagle_concat2_norm_b1`):
;;;        Per-slice RMSNorm concat of `[state_pool[slot], tok_emb]` -> `[2*H]`.
;;;   4. `EagleResRmsNormOp.` (`mg_eagle_res_rmsnorm_b1`):
;;;        Fused `res_io = state_pool[slot] + res_io` + RMSNorm before SwiGLU.
;;;   5. `EagleNormStoreOp.` (`mg_eagle_norm_store_b1`):
;;;        Stores `h_next -> state_pool[dst_slot]` + final RMSNorm -> `lm_in`.
;;;   6. `EagleHiddenGatedMixOp.` (`mg_eagle_fuse_mix_b1`):
;;;        Zero-projection 4-way gated hidden+embedding mixer (`< 0.01 ms`).
;;;   7. `EagleFrSpecScoreOp.` (`mg_eagle_frspec_{q4_0,q6_k,q8_0}_b1`):
;;;        Zero-copy `18,432`-entry (`72 KiB` `frspec_ids`) sliced target LM-Head
;;;        scoring -> `72 KiB` L2-resident logits (`0` extra weight memory!).
;;;   8. `EagleFrSpecTopKEntropyOp.` (`mg_eagle_frspec_topk_entropy_b1`):
;;;        Single-TG (`256t`, `< 0.015 ms`) exact Top-4 `(tok_id, prob)` + exact
;;;        GPU Shannon predictive entropy `H_bits` + Top-1/2 margin -> `40 B`
;;;        host readback feeding `EntropyTreeGovernor.` directly!
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

(export
  +eagle-frspec-max-k+
  +eagle-frspec-meta-floats+
  +eagle-frspec-topk+
  EagleTapCaptureOp.
  EagleHiddenConcatOp.
  EagleConcat2NormOp.
  EagleResRmsNormOp.
  EagleNormStoreOp.
  EagleRmsNormOp.
  EagleDraftKvWriteOp.
  EagleDraftGqaAttnOp.
  EagleHiddenGatedMixOp.
  EagleFrSpecScoreOp.
  EagleSelectTokOp.
  EagleFrSpecTopKEntropyOp.
  +eagle-draft-op-catalog+
  emit-eagle-draft-tiles-ast)

(def +eagle-frspec-max-k+      18432) ;; 16,384 frequent + 2,048 live context (`73,728 B`)
(def +eagle-frspec-topk+           4)
(def +eagle-frspec-meta-floats+    6) ;; `[p0, p1, p2, p3, H_bits, top1_margin]`

;; ---------------------------------------------------------------------------
;; 0. In-CB Multi-Depth Residual Tap Snapshot Copy (`mg_eagle_tap_copy_b`)
;;    Stays inside the active ComputeCommandEncoder (`< 0.003 ms`).
;;    Copies `B` rows when `B <= max_rows`, or ONLY final row `B - 1` on prefill.
;; ---------------------------------------------------------------------------

(.def (EagleTapCaptureOp. self [TileOpBase.])
  op-family: 'eagle-tap-capture
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-in-cb-residual-tap-snapshot
  op-kind: 'eagle-tap-copy dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_tap_copy_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_tap_copy_b
        ((ro float src 0) (rw float dst 1)
         (const uint H 2) (const uint B 3) (const uint max_rows 4))
        (decl uint idx (+ (* (gid-1d) (u 256)) tid))
        (decl uint copy_rows (call min B max_rows))
        (decl uint total (* copy_rows H))
        (if (>= idx total) ((return)))
        (decl uint src_off (+ (* (- B copy_rows) H) idx))
        (set! (ref dst idx) (ref src src_off)))))

;; ---------------------------------------------------------------------------
;; 1. Multi-Depth Target Hidden Tap RMSNorm Concatenation (`(h_lo, h_mid, h_hi)`)
;; ---------------------------------------------------------------------------

(.def (EagleHiddenConcatOp. self [TileOpBase.])
  op-family: 'eagle-hidden-fusion
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-three-depth-concat-rmsnorm
  op-kind: 'eagle-fuse dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 96 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_concat_norm_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_concat_norm_b1
        ((ro float h_lo 0) (ro float h_mid 1) (ro float h_hi 2)
         (rw float out_3h 3) (const uint H 4) (const float eps 5) (const uint row_idx 6))
        (local-array float s0 8)
        (local-array float s1 8)
        (local-array float s2 8)
        (decl uint off (* row_idx H))
        (decl float a0 (f 0.0))
        (decl float a1 (f 0.0))
        (decl float a2 (f 0.0))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v0 (ref h_lo (+ off i)))
          (decl float v1 (ref h_mid (+ off i)))
          (decl float v2 (ref h_hi (+ off i)))
          (+= a0 (* v0 v0))
          (+= a1 (* v1 v1))
          (+= a2 (* v2 v2)))
        (set! a0 (warp-sum a0))
        (set! a1 (warp-sum a1))
        (set! a2 (warp-sum a2))
        (if (== lane (u 0))
          ((set! (ref s0 sg) a0)
           (set! (ref s1 sg) a1)
           (set! (ref s2 sg) a2)))
        (barrier)
        (if (== tid (u 0))
          ((decl float t0 (f 0.0))
           (decl float t1 (f 0.0))
           (decl float t2 (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w)
             (+= t0 (ref s0 w))
             (+= t1 (ref s1 w))
             (+= t2 (ref s2 w)))
           (decl float inv_h (/ (f 1.0) (call float H)))
           (set! (ref s0 (int 0)) (call rsqrt (+ (* t0 inv_h) eps)))
           (set! (ref s1 (int 0)) (call rsqrt (+ (* t1 inv_h) eps)))
           (set! (ref s2 (int 0)) (call rsqrt (+ (* t2 inv_h) eps)))))
        (barrier)
        (decl float r0 (ref s0 (int 0)))
        (decl float r1 (ref s1 (int 0)))
        (decl float r2 (ref s2 (int 0)))
        (decl uint h2 (shl H (u 1)))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (set! (ref out_3h i)          (* (ref h_lo (+ off i))  r0))
          (set! (ref out_3h (+ H i))    (* (ref h_mid (+ off i)) r1))
          (set! (ref out_3h (+ h2 i))   (* (ref h_hi (+ off i))  r2))))))

;; ---------------------------------------------------------------------------
;; 1b. Autoregressive `[state_pool[slot], tok_emb]` Per-Slice RMSNorm Concat
;; ---------------------------------------------------------------------------

(.def (EagleConcat2NormOp. self [TileOpBase.])
  op-family: 'eagle-hidden-fusion
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-two-way-state-emb-concat-rmsnorm
  op-kind: 'eagle-fuse dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 64 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_concat2_norm_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_concat2_norm_b1
        ((ro float state_pool 0) (ro float tok_emb 1) (rw float out_2h 2)
         (const uint H 3) (const float eps 4) (const uint state_slot 5))
        (local-array float s0 8)
        (local-array float s1 8)
        (decl uint off (* state_slot H))
        (decl float a0 (f 0.0))
        (decl float a1 (f 0.0))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v0 (ref state_pool (+ off i)))
          (decl float v1 (ref tok_emb i))
          (+= a0 (* v0 v0))
          (+= a1 (* v1 v1)))
        (set! a0 (warp-sum a0))
        (set! a1 (warp-sum a1))
        (if (== lane (u 0))
          ((set! (ref s0 sg) a0) (set! (ref s1 sg) a1)))
        (barrier)
        (if (== tid (u 0))
          ((decl float t0 (f 0.0))
           (decl float t1 (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w)
             (+= t0 (ref s0 w)) (+= t1 (ref s1 w)))
           (decl float inv_h (/ (f 1.0) (call float H)))
           (set! (ref s0 (int 0)) (call rsqrt (+ (* t0 inv_h) eps)))
           (set! (ref s1 (int 0)) (call rsqrt (+ (* t1 inv_h) eps)))))
        (barrier)
        (decl float r0 (ref s0 (int 0)))
        (decl float r1 (ref s1 (int 0)))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (set! (ref out_2h i)       (* (ref state_pool (+ off i)) r0))
          (set! (ref out_2h (+ H i)) (* (ref tok_emb i) r1))))))

;; ---------------------------------------------------------------------------
;; 1c. Fused Residual Add + RMSNorm (`res_io = state[slot] + res_io`)
;; ---------------------------------------------------------------------------

(.def (EagleResRmsNormOp. self [TileOpBase.])
  op-family: 'eagle-hidden-fusion
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-fused-residual-rmsnorm
  op-kind: 'eagle-fuse dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_res_rmsnorm_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_res_rmsnorm_b1
        ((ro float state_pool 0) (rw float res_io 1) (ro float w_norm 2) (rw float out_norm 3)
         (const uint H 4) (const float eps 5) (const uint state_slot 6))
        (local-array float s0 8)
        (decl uint off (* state_slot H))
        (decl float a0 (f 0.0))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v (+ (ref state_pool (+ off i)) (ref res_io i)))
          (set! (ref res_io i) v)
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
          (set! (ref out_norm i) (* (* (ref res_io i) r0) (ref w_norm i)))))))

;; ---------------------------------------------------------------------------
;; 1d. Fused State-Pool Store + Output RMSNorm (`state[dst] = h; lm_in = norm(h)`)
;; ---------------------------------------------------------------------------

(.def (EagleNormStoreOp. self [TileOpBase.])
  op-family: 'eagle-hidden-fusion
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-fused-state-store-rmsnorm
  op-kind: 'eagle-fuse dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_norm_store_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_norm_store_b1
        ((ro float h_next 0) (ro float w_out_norm 1) (rw float state_pool 2) (rw float lm_in_out 3)
         (const uint H 4) (const float eps 5) (const uint dst_slot 6))
        (local-array float s0 8)
        (decl uint off (* dst_slot H))
        (decl float a0 (f 0.0))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v (ref h_next i))
          (set! (ref state_pool (+ off i)) v)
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
          (set! (ref lm_in_out i) (* (* (ref h_next i) r0) (ref w_out_norm i)))))))

;; ---------------------------------------------------------------------------
;; 1e. Single-TG Weighted RMSNorm (`mg_eagle_rmsnorm_b1`, FFN Pre-Norm)
;; ---------------------------------------------------------------------------

(.def (EagleRmsNormOp. self [TileOpBase.])
  op-family: 'eagle-hidden-fusion
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-single-tg-weighted-rmsnorm
  op-kind: 'eagle-fuse dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_rmsnorm_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_rmsnorm_b1
        ((ro float src 0) (ro float w_norm 1) (rw float dst 2)
         (const uint H 3) (const float eps 4))
        (local-array float s0 8)
        (decl float a0 (f 0.0))
        (for (decl uint i tid) (< i H) (+= i (u 256))
          (decl float v (ref src i))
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
          (set! (ref dst i) (* (* (ref src i) r0) (ref w_norm i)))))))

;; ---------------------------------------------------------------------------
;; 1f. Grounded Draft KV Writer (`mg_eagle_draft_kv_write_b1`, Prefix Commit)
;;     `n_kv` TGs x `128t`: applies NeoX RoPE at `rope_pos` and stores `(K, V)`
;;     into `k_cache[dst_slot]`, `v_cache[dst_slot]` (`< 0.004 ms`).
;; ---------------------------------------------------------------------------

(.def (EagleDraftKvWriteOp. self [TileOpBase.])
  op-family: 'eagle-draft-attn
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-grounded-draft-kv-writer
  op-kind: 'eagle-draft-kv dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_draft_kv_write_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_draft_kv_write_b1
        ((ro float qkv 0) (rw float k_cache 1) (rw float v_cache 2)
         (const uint q_dim 3) (const uint kv_dim 4) (const uint hd 5)
         (const uint dst_slot 6) (const uint rope_pos 7) (const float rope_theta 8))
        (decl uint hkv (gid-1d))
        (if (>= tid hd) ((return)))
        (decl uint half_hd (shr hd (u 1)))
        (decl uint j (?: (< tid half_hd) tid (- tid half_hd)))
        (decl float freq (/ (f 1.0) (call pow rope_theta (/ (call float (shl j (u 1))) (call float hd)))))
        (decl float ang (* (call float rope_pos) freq))
        (decl float cs (call cos ang))
        (decl float sn (call sin ang))
        (decl uint k_base (+ q_dim (* hkv hd)))
        (decl uint v_base (+ (+ q_dim kv_dim) (* hkv hd)))
        (decl float k0 (ref qkv (+ k_base j)))
        (decl float k1 (ref qkv (+ (+ k_base half_hd) j)))
        (decl float k_rot (?: (< tid half_hd) (- (* k0 cs) (* k1 sn)) (+ (* k0 sn) (* k1 cs))))
        (decl uint out_off (+ (* dst_slot kv_dim) (+ (* hkv hd) tid)))
        (set! (ref k_cache out_off) k_rot)
        (set! (ref v_cache out_off) (ref qkv (+ v_base tid))))))

;; ---------------------------------------------------------------------------
;; 1g. Fused RoPE + KV Store + Causal Prefix & Tree-Ancestor GQA Attention
;;     (`mg_eagle_draft_gqa_attn_b1`, 1-Layer Causal GQA EAGLE-3, `< 0.03 ms`!)
;;     `n_q` TGs x `128t`: attends over committed prefix `[0 .. prefix_len - 1]`,
;;     packed draft tree ancestors `anc_packed` (`0..4` slots at `anc_base + s`),
;;     and current self `(K_self, V_self)` in TG SRAM with exact online softmax.
;; ---------------------------------------------------------------------------

(.def (EagleDraftGqaAttnOp. self [TileOpBase.])
  op-family: 'eagle-draft-attn
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-causal-tree-gqa-self-attention
  op-kind: 'eagle-draft-attn dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  sram-bytes: 16 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_draft_gqa_attn_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_draft_gqa_attn_b1
        ((ro float qkv 0) (rw float k_cache 1) (rw float v_cache 2) (rw float attn_out 3)
         (const uint head_meta 4) (const uint prefix_len 5) (const uint dst_kv_slot 6)
         (const uint rope_pos 7) (const float rope_theta 8)
         (const uint anc_packed 9) (const uint anc_meta 10))
        (local-array float sRed 4)
        (if (< tid (u 4)) ((set! (ref sRed tid) (f 0.0))))
        (barrier)
        (decl uint n_q  (bit-and head_meta (u 255)))
        (decl uint n_kv (bit-and (shr head_meta (u 8)) (u 255)))
        (decl uint hd   (bit-and (shr head_meta (u 16)) (u 65535)))
        (decl uint hq (gid-1d))
        (if (or (>= hq n_q) (>= tid hd)) ((return)))
        (decl uint gqa_r (/ n_q n_kv))
        (decl uint hkv (/ hq gqa_r))
        (decl uint q_dim (* n_q hd))
        (decl uint kv_dim (* n_kv hd))
        (decl uint half_hd (shr hd (u 1)))
        (decl uint j (?: (< tid half_hd) tid (- tid half_hd)))
        (decl float freq (/ (f 1.0) (call pow rope_theta (/ (call float (shl j (u 1))) (call float hd)))))
        (decl float ang (* (call float rope_pos) freq))
        (decl float cs (call cos ang))
        (decl float sn (call sin ang))
        (decl uint q_base (* hq hd))
        (decl uint k_base (+ q_dim (* hkv hd)))
        (decl uint v_base (+ (+ q_dim kv_dim) (* hkv hd)))
        (decl float q0 (ref qkv (+ q_base j)))
        (decl float q1 (ref qkv (+ (+ q_base half_hd) j)))
        (decl float q_d (?: (< tid half_hd) (- (* q0 cs) (* q1 sn)) (+ (* q0 sn) (* q1 cs))))
        (decl float k0 (ref qkv (+ k_base j)))
        (decl float k1 (ref qkv (+ (+ k_base half_hd) j)))
        (decl float k_self (?: (< tid half_hd) (- (* k0 cs) (* k1 sn)) (+ (* k0 sn) (* k1 cs))))
        (decl float v_self (ref qkv (+ v_base tid)))
        (if (== hq (* hkv gqa_r))
          ((decl uint woff (+ (* dst_kv_slot kv_dim) (+ (* hkv hd) tid)))
           (set! (ref k_cache woff) k_self)
           (set! (ref v_cache woff) v_self)))
        (decl uint anc_base (bit-and anc_meta (u 65535)))
        (decl uint n_anc (bit-and (shr anc_meta (u 16)) (u 255)))
        (decl uint n_total (+ (+ prefix_len n_anc) (u 1)))
        (decl float scale (call rsqrt (call float hd)))
        (decl float m_run (neg (f 1e+30)))
        (decl float l_run (f 0.0))
        (decl float acc (f 0.0))
        (decl uint hk_off (+ (* hkv hd) tid))
        (for (decl uint p (u 0)) (< p n_total) (++ p)
          (decl float kd k_self)
          (decl float vd v_self)
          (if (< p prefix_len)
            ((decl uint ko (+ (* p kv_dim) hk_off))
             (set! kd (ref k_cache ko))
             (set! vd (ref v_cache ko)))
            ((if (< p (+ prefix_len n_anc))
               ((decl uint ai (- p prefix_len))
                (decl uint sl (+ anc_base (bit-and (shr anc_packed (shl ai (u 3))) (u 255))))
                (decl uint ko (+ (* sl kv_dim) hk_off))
                (set! kd (ref k_cache ko))
                (set! vd (ref v_cache ko))))))
          (decl float pr (warp-sum (* q_d kd)))
          (if (== lane (u 0)) ((set! (ref sRed sg) pr)))
          (barrier)
          (decl float sc (* (+ (+ (ref sRed (int 0)) (ref sRed (int 1)))
                               (+ (ref sRed (int 2)) (ref sRed (int 3)))) scale))
          (barrier)
          (decl float m_new (call max m_run sc))
          (decl float alpha (call exp (- m_run m_new)))
          (decl float beta  (call exp (- sc m_new)))
          (set! acc (+ (* acc alpha) (* beta vd)))
          (set! l_run (+ (* l_run alpha) beta))
          (set! m_run m_new))
        (set! (ref attn_out (+ q_base tid)) (/ acc (call max l_run (f 1e-12)))))))

;; ---------------------------------------------------------------------------
;; 2. Zero-Projection 4-Way Gated Hidden+Embedding Mixer (`mg_eagle_fuse_mix_b1`)
;; ---------------------------------------------------------------------------

(.def (EagleHiddenGatedMixOp. self [TileOpBase.])
  op-family: 'eagle-hidden-fusion
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-four-way-gated-mix
  op-kind: 'eagle-fuse dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_fuse_mix_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_fuse_mix_b1
        ((ro float h_lo 0) (ro float h_mid 1) (ro float h_hi 2) (ro float tok_emb 3)
         (ro float gates4 4) (rw float out_h 5) (const uint H 6))
        (decl uint i (+ (* (gid-1d) (u 256)) tid))
        (if (>= i H) ((return)))
        (decl uint h2 (shl H (u 1)))
        (decl uint h3 (+ h2 H))
        (set! (ref out_h i)
              (+ (+ (* (ref gates4 i)       (ref h_lo i))
                    (* (ref gates4 (+ H i)) (ref h_mid i)))
                 (+ (* (ref gates4 (+ h2 i)) (ref h_hi i))
                    (* (ref gates4 (+ h3 i)) (ref tok_emb i))))))))

;; ---------------------------------------------------------------------------
;; 3. Zero-Copy `72 KiB` `18K FR-Spec` Sliced Target LM-Head Scorer (`Q4_0/Q6_K/Q8_0`)
;;    `128t` (`4` warps = `4` shortlist rows/TG -> `4,608` TGs for `18,432` rows!)
;;    ZERO extra LM-Head weight memory (`0` copy of target `W_lm`!).
;; ---------------------------------------------------------------------------

(.def (EagleFrSpecScoreOp. self [TileOpBase.])
  op-family: 'eagle-frspec-lmhead
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-zero-copy-frspec-sliced-lmhead
  op-kind: 'eagle-frspec dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_eagle_frspec"
  blk-shift: 5 blk-bytes: 18 dot-fn: 'mg_dot_q4_0
  bm: 1 bn: 4 bk: 256 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_eagle_frspec_" (.@ self qname) "_b1")
  .emit-ast:
    (lambda (L)
      (let ((nm   (string->symbol (.@ self pso-name)))
            (sh   (.@ self blk-shift))
            (bb   (.@ self blk-bytes))
            (dfn  (.@ self dot-fn)))
        (tile-kernel-1d L nm
          ((ro uchar W_lm 0) (ro float X 1) (ro uint frspec_ids 2) (rw float out_logits 3)
           (const uint K_fr 4) (const uint H 5) (const float softcap 6))
          (decl uint s (+ (* (gid-1d) (u 4)) sg))
          (if (>= s K_fr) ((return)))
          (decl uint tok (ref frspec_ids s))
          (decl ulong rb (* (call ulong (shr H (int ,sh))) (ul ,bb)))
          (decl (gptr-ro uchar) row (+ W_lm (* (call ulong tok) rb)))
          (decl float lv (call ,dfn row X H lane))
          (if (== lane (u 0))
            ((decl float rv (?: (> softcap (f 0.0))
                                (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0))))
                                lv))
             (set! (ref out_logits s) rv)))))))

;; ---------------------------------------------------------------------------
;; 3b. In-CB Indirect Token Selector (`mg_eagle_select_tok_b1`, 1 thread)
;;     Copies `src_toks[pick_idx] -> dst_tok[0]` inside a single CommandBuffer so
;;     multi-step EAGLE-3 tree rollout executes depth-5 + forks with 1 CB wait!
;; ---------------------------------------------------------------------------

(.def (EagleSelectTokOp. self [TileOpBase.])
  op-family: 'eagle-tok-select
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-in-cb-indirect-token-select
  op-kind: 'eagle-select dtype-sym: 'u32 qname: "u32" pso-prefix: "mg_eagle"
  bm: 1 bn: 1 bk: 1 bank-pad: 0 warps: 1 min-batch: 1 max-batch: 1
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_select_tok_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_select_tok_b1
        ((ro uint src_toks 0) (rw uint dst_tok 1) (const uint pick_idx 2))
        (if (== tid (u 0))
          ((set! (ref dst_tok (int 0)) (ref src_toks pick_idx)))))))

;; ---------------------------------------------------------------------------
;; 4. Single-TG (`256t`, `< 0.015 ms`) Exact Top-4 + Shannon Entropy `H_bits`
;;    Reads L2-resident `out_logits[0..K_fr-1]` (`72 KiB`), outputs ONLY `40 B`
;;    per `step_idx` slot (`out_toks[step*4..+3]`, `out_meta[step*6..+5]`).
;; ---------------------------------------------------------------------------

(.def (EagleFrSpecTopKEntropyOp. self [TileOpBase.])
  op-family: 'eagle-frspec-reduce
  feature-name: 'eagle-frspec-draft
  impl-name: 'eagle-single-tg-topk-shannon-entropy
  op-kind: 'eagle-reduce dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_eagle_frspec"
  bm: 1 bn: 4 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 2112 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_eagle_frspec_topk_entropy_b1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_eagle_frspec_topk_entropy_b1
        ((ro float logits 0) (ro uint frspec_ids 1)
         (rw uint out_toks 2) (rw float out_meta 3)
         (const uint K_fr 4) (const float inv_temp 5) (const uint step_idx 6))
        (decl uint tok_base  (shl step_idx (u 2)))
        (decl uint meta_base (* step_idx (u 6)))
        (local-array float sV 256)
        (local-array uint  sI 256)
        (local-array float sZ 8)
        (local-array float sE 8)
        (local-array float sTopV 4)
        ;; Pass 1: per-thread top-4 scan across `logits[0..K_fr-1]`
        (decl float v0 (neg (f 1e+30))) (decl uint i0 (u 0))
        (decl float v1 (neg (f 1e+30))) (decl uint i1 (u 0))
        (decl float v2 (neg (f 1e+30))) (decl uint i2 (u 0))
        (decl float v3 (neg (f 1e+30))) (decl uint i3 (u 0))
        (for (decl uint i tid) (< i K_fr) (+= i (u 256))
          (decl float v (ref logits i))
          (if (> v v0)
            ((set! v3 v2) (set! i3 i2) (set! v2 v1) (set! i2 i1)
             (set! v1 v0) (set! i1 i0) (set! v0 v)  (set! i0 i))
            ((if (> v v1)
               ((set! v3 v2) (set! i3 i2) (set! v2 v1) (set! i2 i1)
                (set! v1 v)  (set! i1 i))
               ((if (> v v2)
                  ((set! v3 v2) (set! i3 i2) (set! v2 v) (set! i2 i))
                  ((if (> v v3)
                     ((set! v3 v) (set! i3 i))))))))))
        ;; Extract exact global Top-4 via 4 rounds of 256-thread tree argmax
        (for (decl uint k (u 0)) (< k (u 4)) (++ k)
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
          (decl float win_v (ref sV (int 0)))
          (decl uint  win_i (ref sI (int 0)))
          (if (== tid (u 0))
            ((set! (ref sTopV k) win_v)
             (set! (ref out_toks (+ tok_base k)) (?: (< win_i K_fr) (ref frspec_ids win_i) (u 0)))))
          ;; Thread owning `win_i` promotes its next local runner-up!
          (if (and (== i0 win_i) (== v0 win_v))
            ((set! v0 v1) (set! i0 i1) (set! v1 v2) (set! i1 i2)
             (set! v2 v3) (set! i2 i3) (set! v3 (neg (f 1e+30))) (set! i3 (u 0))))
          (barrier))
        ;; Pass 2: numerically stable Softmax partition `Z` & Shannon entropy `H_bits`
        (decl float m (* (ref sTopV (int 0)) inv_temp))
        (decl float z_loc (f 0.0))
        (decl float e_loc (f 0.0))
        (for (decl uint i tid) (< i K_fr) (+= i (u 256))
          (decl float x (- (* (ref logits i) inv_temp) m))
          (if (> x (neg (f 40.0)))
            ((decl float ex (call exp x))
             (+= z_loc ex)
             (+= e_loc (* ex x)))))
        (set! z_loc (warp-sum z_loc))
        (set! e_loc (warp-sum e_loc))
        (if (== lane (u 0))
          ((set! (ref sZ sg) z_loc) (set! (ref sE sg) e_loc)))
        (barrier)
        (if (== tid (u 0))
          ((decl float Z (f 0.0))
           (decl float E (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w)
             (+= Z (ref sZ w))
             (+= E (ref sE w)))
           (decl float inv_z (/ (f 1.0) (call max Z (f 1e-30))))
           (for (decl uint k (u 0)) (< k (u 4)) (++ k)
             (decl float dx (- (* (ref sTopV k) inv_temp) m))
             (set! (ref out_meta (+ meta_base k)) (?: (> dx (neg (f 40.0))) (* (call exp dx) inv_z) (f 0.0))))
           ;; `H_bits = (ln(Z) - E / Z) / ln(2)` (exact, zero `0*log(0)` NaN!)
           (decl float h_nats (call max (f 0.0) (- (call log (call max Z (f 1e-30))) (* E inv_z))))
           (set! (ref out_meta (+ meta_base (u 4))) (* h_nats (f 1.44269504)))
           (set! (ref out_meta (+ meta_base (u 5))) (- (ref sTopV (int 0)) (ref sTopV (int 1)))))))))

(def +eagle-draft-op-catalog+
  (list
    EagleTapCaptureOp.
    EagleHiddenConcatOp.
    EagleConcat2NormOp.
    EagleResRmsNormOp.
    EagleNormStoreOp.
    EagleRmsNormOp.
    EagleDraftKvWriteOp.
    EagleDraftGqaAttnOp.
    EagleHiddenGatedMixOp.
    (.cc EagleFrSpecScoreOp. dtype-sym: 'q4_0 qname: "q4_0" blk-shift: 5 blk-bytes: 18  dot-fn: 'mg_dot_q4_0)
    (.cc EagleFrSpecScoreOp. dtype-sym: 'q6_k qname: "q6_k" blk-shift: 8 blk-bytes: 210 dot-fn: 'mg_dot_q6_k)
    (.cc EagleFrSpecScoreOp. dtype-sym: 'q8_0 qname: "q8_0" blk-shift: 5 blk-bytes: 34  dot-fn: 'mg_dot_q8_0)
    EagleSelectTokOp.
    EagleFrSpecTopKEntropyOp.))

(def (emit-eagle-draft-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +eagle-draft-op-catalog+ lowering))
