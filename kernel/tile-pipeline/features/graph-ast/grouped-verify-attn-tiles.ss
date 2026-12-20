;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native POO + `kernel/s-tile-lang/syntax.ss` 5-Backend Portable Q-Grouped Single-Read KV
;;; Verify GQA (`B = 5..32`, `D = 128/256/512`) Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/grouped-verify-attn-tiles.ss`).
;;;
;;; Silicon Physics Basis (ADR-0246, Lean Theorem 15 `bt8k_grouped_verify_gqa_kv_reuse_and_safetensors_fold`):
;;;   - `GqaGroupedVerifyOp.` (`mg_gqa_vgrp_d128_b`, `mg_gqa_vgrp_d256_b`,
;;;     `mg_gqa_vgrp_d512_b`, `256t` = `8` warps = `8` `(hq, b)` queries per TG):
;;;     Cooperatively stages `T_BLK` (`8` for `D=128/256`, `4` for `D=512`) KV
;;;     vectors ONCE into `4-8 KiB` TG SRAM (`sK/sV`) per `hkv` and serves all
;;;     `8` warp-resident queries simultaneously (`8x` fewer KV DRAM reads and
;;;     `2x` fewer barriers on `B = 5..32` verify waves!).
;;;   - Supports linear causal, `is_tree=1` (`ancestor_mask`), `is_tree=2`
;;;     (`cb_mode`), SWA window, `kv_cap` ring wrap, and `gated_q` in FP32.
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats)

(export
  GqaGroupedVerifyOp.
  +grouped-verify-attn-catalog+
  emit-grouped-verify-attn-tiles-ast)

(.def (GqaGroupedVerifyOp. self [TileOpBase.])
  op-family: 'grouped-verify-gqa-attn
  feature-name: 'q-grouped-single-read-kv-verify-gqa
  impl-name: 'sram-staged-8warp-single-read-kv-gqa-verify
  op-kind: 'gqa-attn dtype-sym: 'f16 qname: "f16" pso-prefix: "mg_gqa_vgrp"
  n-f4: 2 t-blk: 8 bm: 8 bn: 8 bk: 256 bank-pad: 0 warps: 8 min-batch: 5 max-batch: 32
  sram-bytes: 8192 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_gqa_vgrp_d" (number->string (* (.@ self n-f4) 128)) "_b")
  .emit-ast:
    (lambda (L)
      (let* ((n-f4  (.@ self n-f4))
             (t-blk (.@ self t-blk))
             (D     (* n-f4 128))
             (d4    (* n-f4 32))
             (sh-n  (* t-blk d4))
             (cs    (%iota n-f4))
             (nm    (string->symbol (.@ self pso-name)))
             (q-sym (lambda (c) (%sym "q" c)))
             (a-sym (lambda (c) (%sym "a" c)))
             (v-sym (lambda (c) (%sym "v" c)))
             (sram-dot-expr
               (let lp ((xs cs))
                 (let ((term (tile-ir L (dot ,(q-sym (car xs))
                                             (f16x4->f32x4 (ref sK (+ (+ (* j (u ,d4)) (u ,(* (car xs) 32))) lane)))))))
                   (if (null? (cdr xs)) term `(+ ,term ,(lp (cdr xs)))))))
             (gmem-dot-expr
               (let lp ((xs cs))
                 (let ((term (tile-ir L (dot ,(q-sym (car xs))
                                             (f16x4->f32x4 (ref kp (+ (u ,(* (car xs) 32)) lane)))))))
                   (if (null? (cdr xs)) term `(+ ,term ,(lp (cdr xs)))))))
             (load-kv-stmts
               (cond
                 ((= n-f4 1)
                  (tile-ir-stmts L
                    (decl uint lj (shr tid (int 5)))
                    (decl uint lc (bit-and tid (u 31)))
                    (decl uint lt (+ t0 lj))
                    (if (< lt shared_end)
                      ((decl uint sl (?: need_mod (% lt (field p kv_cap)) lt))
                       (decl ulong bs (+ (* (call ulong sl) kv_stride) h_off))
                       (decl (gptr-ro half4) kp4 (cast-ro half4 (+ kv_k bs)))
                       (decl (gptr-ro half4) vp4 (cast-ro half4 (+ kv_v bs)))
                       (set! (ref sK tid) (ref kp4 lc))
                       (set! (ref sV tid) (ref vp4 lc))))))
                 ((= n-f4 2)
                  (tile-ir-stmts L
                    (decl uint lj0 (shr tid (int 6)))
                    (decl uint lc  (bit-and tid (u 63)))
                    (decl uint lt0 (+ t0 lj0))
                    (if (< lt0 shared_end)
                      ((decl uint sl0 (?: need_mod (% lt0 (field p kv_cap)) lt0))
                       (decl ulong bs0 (+ (* (call ulong sl0) kv_stride) h_off))
                       (decl (gptr-ro half4) kp0 (cast-ro half4 (+ kv_k bs0)))
                       (decl (gptr-ro half4) vp0 (cast-ro half4 (+ kv_v bs0)))
                       (set! (ref sK tid) (ref kp0 lc))
                       (set! (ref sV tid) (ref vp0 lc))))
                    (decl uint lt1 (+ lt0 (u 4)))
                    (if (< lt1 shared_end)
                      ((decl uint sl1 (?: need_mod (% lt1 (field p kv_cap)) lt1))
                       (decl ulong bs1 (+ (* (call ulong sl1) kv_stride) h_off))
                       (decl (gptr-ro half4) kp1 (cast-ro half4 (+ kv_k bs1)))
                       (decl (gptr-ro half4) vp1 (cast-ro half4 (+ kv_v bs1)))
                       (set! (ref sK (+ tid (u 256))) (ref kp1 lc))
                       (set! (ref sV (+ tid (u 256))) (ref vp1 lc))))))
                 (else
                  (tile-ir-stmts L
                    (decl uint lj (shr tid (int 6)))
                    (decl uint lc (bit-and tid (u 63)))
                    (decl uint lt (+ t0 lj))
                    (if (< lt shared_end)
                      ((decl uint sl (?: need_mod (% lt (field p kv_cap)) lt))
                       (decl ulong bs (+ (* (call ulong sl) kv_stride) h_off))
                       (decl (gptr-ro half4) kp4 (cast-ro half4 (+ kv_k bs)))
                       (decl (gptr-ro half4) vp4 (cast-ro half4 (+ kv_v bs)))
                       (decl uint so (+ (* lj (u 128)) lc))
                       (set! (ref sK so) (ref kp4 lc))
                       (set! (ref sK (+ so (u 64))) (ref kp4 (+ lc (u 64))))
                       (set! (ref sV so) (ref vp4 lc))
                       (set! (ref sV (+ so (u 64))) (ref vp4 (+ lc (u 64))))))))))
             (sram-softmax-stmts
               (tile-ir-stmts L
                 (decl float dot_v ,sram-dot-expr)
                 (decl float score (* (warp-sum dot_v) (field p scale)))
                 (for-unroll (c cs)
                   (decl float4 ,(v-sym c) (f16x4->f32x4 (ref sV (+ (+ (* j (u ,d4)) (u ,(* c 32))) lane)))))
                 (if (> score m_sg)
                   ((decl float alpha (call exp (- m_sg score)))
                    (decl float4 a4 (call float4 alpha))
                    (for-unroll (c cs) (set! ,(a-sym c) (fma ,(a-sym c) a4 ,(v-sym c))))
                    (set! l_sg (fma l_sg alpha (f 1.0)))
                    (set! m_sg score))
                   ((decl float beta (call exp (- score m_sg)))
                    (decl float4 b4 (call float4 beta))
                    (for-unroll (c cs) (set! ,(a-sym c) (fma ,(v-sym c) b4 ,(a-sym c))))
                    (+= l_sg beta))))))
        (tile-kernel-2d-tid L nm
          ((ro float Q 0) (ro half kv_k 1) (ro half kv_v 2) (rw float out 3)
           (const MgAttnParams p 4) (ro MgEmmuKvPlan tm 5) (const uint n_grp_q 6))
          (decl uint hkv (gid-x))
          (if (>= hkv (field p n_kv)) ((return)))
          (local-array half4 sK sh-n)
          (local-array half4 sV sh-n)
          (decl uint gsize (/ (field p n_q) (field p n_kv)))
          (decl uint qidx (+ (* (gid-y) (u 8)) sg))
          (decl bool valid (< qidx n_grp_q))
          (decl uint qc (?: valid qidx (u 0)))
          (decl uint b (/ qc gsize))
          (decl uint hq (+ (* hkv gsize) (- qc (* b gsize))))
          (decl uint q_stride (* (?: (field p gated_q) (* (u 2) (field p n_q)) (field p n_q)) (u ,D)))
          (decl (gptr-ro float) qh (+ (+ Q (* b q_stride)) (* (?: (field p gated_q) (* (u 2) hq) hq) (u ,D))))
          (decl (gptr-ro float) gh (?: (field p gated_q) (+ qh (u ,D)) qh))
          (decl (gptr-ro float4) qh4 (cast-ro float4 qh))
          (decl (gptr-ro float4) gh4 (cast-ro float4 gh))
          (for-unroll (c cs) (decl float4 ,(q-sym c) (ref qh4 (+ (u ,(* c 32)) lane))))
          (for-unroll (c cs) (decl float4 ,(a-sym c) (call float4 (f 0.0))))
          (decl uint pos0 (- (field p t_end) (u 1)))
          (decl uint is_tree (ptr-field tm is_tree))
          (decl bool cb_mode (== is_tree (u 2)))
          (decl uint cb_p (ptr-field tm spine_pos0))
          (decl uint cb_s (ptr-field tm reserved))
          (decl uint cb_d (ref (ptr-field tm depth) b))
          (decl uint eff_end
            (?: cb_mode (+ (+ cb_p cb_d) (u 1))
                (?: (!= is_tree (u 0)) (+ (+ pos0 cb_d) (u 1)) (+ (field p t_end) b))))
          (decl uint swa_w (?: (> (field p t_start) (u 0)) (field p t_start) (field p kv_cap)))
          (decl uint t_start (?: (and (> swa_w (u 0)) (> eff_end swa_w)) (- eff_end swa_w) (u 0)))
          (decl uint t_lim
            (?: cb_mode (+ (+ cb_p cb_d) (u 1))
                (?: (!= is_tree (u 0)) (+ pos0 (ptr-field tm n_nodes)) (+ (field p t_end) b))))
          (decl uint t_loop_start
            (?: cb_mode t_start (?: (!= is_tree (u 0)) (call min t_start pos0) t_start)))
          (decl ulong bmask (?: (== is_tree (u 1)) (ref (ptr-field tm ancestor_mask) b) (ul 0)))
          (decl uint b_lo (/ (* (gid-y) (u 8)) gsize))
          (decl uint q_hi (call min (+ (* (gid-y) (u 8)) (u 7)) (?: (> n_grp_q (u 0)) (- n_grp_q (u 1)) (u 0))))
          (decl uint b_hi (/ q_hi gsize))
          (decl uint eff_lo
            (?: cb_mode (+ cb_p (u 1)) (?: (!= is_tree (u 0)) (+ pos0 (u 1)) (+ (field p t_end) b_lo))))
          (decl uint t_min_raw (?: (and (> swa_w (u 0)) (> eff_lo swa_w)) (- eff_lo swa_w) (u 0)))
          (decl uint t_min (?: (== is_tree (u 1)) (call min t_min_raw pos0) t_min_raw))
          (decl uint shared_end
            (?: cb_mode cb_p (?: (!= is_tree (u 0)) (+ pos0 (ptr-field tm n_nodes)) (+ (field p t_end) (+ b_hi (u 1))))))
          (decl ulong kv_stride (* (call ulong (field p n_kv)) (ul ,D)))
          (decl ulong h_off (* (call ulong hkv) (ul ,D)))
          (decl bool need_mod (and (> (field p kv_cap) (u 0)) (or cb_mode (> shared_end (field p kv_cap)))))
          (decl float m_sg (neg (f 1e+30)))
          (decl float l_sg (f 0.0))
          (for (decl uint t0 t_min) (< t0 shared_end) (+= t0 (u ,t-blk))
            (splice load-kv-stmts)
            (barrier)
            (decl uint cnt (call min (u ,t-blk) (- shared_end t0)))
            (if valid
              ((for (decl uint j (u 0)) (< j cnt) (++ j)
                 (decl uint t (+ t0 j))
                 (if (or (< t t_loop_start) (>= t t_lim)) ((continue)))
                 (if (and (== is_tree (u 1)) (>= t pos0))
                   ((decl uint tj (- t pos0))
                    (if (== (bit-and (shr bmask tj) (ul 1)) (ul 0)) ((continue)))))
                 (splice sram-softmax-stmts))))
            (barrier))
          (if (and cb_mode valid)
            ((for (decl uint t (call max t_loop_start cb_p)) (< t t_lim) (++ t)
               (decl uint phys_t (+ (+ cb_p (* b cb_s)) (- t cb_p)))
               (decl uint sl (?: (> (field p kv_cap) (u 0)) (% phys_t (field p kv_cap)) phys_t))
               (decl ulong bs (+ (* (call ulong sl) kv_stride) h_off))
               (decl (gptr-ro half4) kp (cast-ro half4 (+ kv_k bs)))
               (decl float dot_v ,gmem-dot-expr)
               (decl float score (* (warp-sum dot_v) (field p scale)))
               (decl (gptr-ro half4) vp (cast-ro half4 (+ kv_v bs)))
               (for-unroll (c cs) (decl float4 ,(v-sym c) (f16x4->f32x4 (ref vp (+ (u ,(* c 32)) lane)))))
               (if (> score m_sg)
                 ((decl float alpha (call exp (- m_sg score)))
                  (decl float4 a4 (call float4 alpha))
                  (for-unroll (c cs) (set! ,(a-sym c) (fma ,(a-sym c) a4 ,(v-sym c))))
                  (set! l_sg (fma l_sg alpha (f 1.0)))
                  (set! m_sg score))
                 ((decl float beta (call exp (- score m_sg)))
                  (decl float4 b4 (call float4 beta))
                  (for-unroll (c cs) (set! ,(a-sym c) (fma ,(v-sym c) b4 ,(a-sym c))))
                  (+= l_sg beta))))))
          (if valid
            ((decl float inv_l (/ (f 1.0) (call max l_sg (f 1e-30))))
             (decl (gptr-rw float) oh (+ out (* (+ (* b (field p n_q)) hq) (u ,D))))
             (for-unroll (c cs)
               (scope
                 (decl float4 ov (* ,(a-sym c) inv_l))
                 (if (field p gated_q)
                   ((decl float4 gv (ref gh4 (+ (u ,(* c 32)) lane)))
                    (set! ov (call float4
                               (* (field ov x) (call mg_sig (field gv x)))
                               (* (field ov y) (call mg_sig (field gv y)))
                               (* (field ov z) (call mg_sig (field gv z)))
                               (* (field ov w) (call mg_sig (field gv w)))))))
                 (decl uint d0 (+ (u ,(* c 128)) (* lane (u 4))))
                 (set! (ref oh (+ d0 (u 0))) (field ov x))
                 (set! (ref oh (+ d0 (u 1))) (field ov y))
                 (set! (ref oh (+ d0 (u 2))) (field ov z))
                 (set! (ref oh (+ d0 (u 3))) (field ov w))))))))))

(def +grouped-verify-attn-catalog+
  (list
    (.cc GqaGroupedVerifyOp. n-f4: 1 t-blk: 8 bk: 128 sram-bytes: 4096)
    (.cc GqaGroupedVerifyOp. n-f4: 2 t-blk: 8 bk: 256 sram-bytes: 8192)
    (.cc GqaGroupedVerifyOp. n-f4: 4 t-blk: 4 bk: 512 sram-bytes: 8192)))

(def (emit-grouped-verify-attn-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +grouped-verify-attn-catalog+ lowering))
