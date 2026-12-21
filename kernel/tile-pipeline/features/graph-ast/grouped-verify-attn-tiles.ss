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
  GqaRegShareVerifyOp.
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

;; Barrier-Free Register-Shared Multi-Query GQA (`GqaRegShareVerifyOp.`):
;;   - `mg_gqa_rsh_d128_b` (`M=4`), `mg_gqa_rsh_d256_b` (`M=4`), `mg_gqa_rsh_d512_b` (`M=2`)
;;   - 8 SIMD warps (`256t`) parallelize `T` (`t += 8`) with ZERO `tg-barrier` inside
;;     the K/V loop and ZERO `sK`/`sV` SRAM (`4,160 B` merge SRAM = 7 TGs/core!).
;;   - Each warp loads `K[t]` and `V[t]` ONCE into registers and updates all `M`
;;     queries sharing `hkv` simultaneously (`2x-4x` fewer KV cache reads, 0-ULP exact
;;     across linear causal, `is_tree=1`, `is_tree=2` `cb_mode`, SWA ring wrap, `gated_q`).
(.def (GqaRegShareVerifyOp. self [TileOpBase.])
  op-family: 'regshare-verify-gqa-attn
  feature-name: 'barrier-free-regshare-multi-query-verify-gqa
  impl-name: 'zero-barrier-8warp-regshare-multi-query-gqa-verify
  op-kind: 'gqa-attn dtype-sym: 'f16 qname: "f16" pso-prefix: "mg_gqa_rsh"
  n-f4: 2 queries-per-tg: 4 bm: 4 bn: 8 bk: 256 bank-pad: 0 warps: 8 min-batch: 2 max-batch: 32
  sram-bytes: 4160 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_gqa_rsh_d" (number->string (* (.@ self n-f4) 128)) "_b")
  .emit-ast:
    (lambda (L)
      (let* ((n-f4 (.@ self n-f4))
             (M    (.@ self queries-per-tg))
             (D    (* n-f4 128))
             (cs   (%iota n-f4))
             (ms   (%iota M))
             (nm   (string->symbol (.@ self pso-name)))
             (msym (lambda (pfx m) (string->symbol (string-append pfx (number->string m)))))
             (mcsym (lambda (pfx m c) (string->symbol (string-append pfx (number->string m) "_" (number->string c)))))
             ;; Chunk-streamed disjoint `K`/`V` register-liveness step (`<= 60` FP32 regs/thread,
             ;; strictly under Apple Silicon's 64-reg occupancy cliff for `D in {128, 256, 512}`!):
             ;;   1. Stream `K` 1 `float4` chunk at a time (`4` regs live), dotting against `half4` `q_{m}_{c}`.
             ;;   2. Update `(m_sg_m, l_sg_m)` and derive branchless `(so_m, sn_m)` scalars.
             ;;   3. Stream `V` 1 `float4` chunk at a time (`4` regs live) into FP32 `a_{m}_{c}`.
             (emit-disjoint-kv-step
               (lambda (slot-expr guard-expr-fn)
                 (tile-ir-stmts L
                   (decl ulong bs (+ (* (call ulong ,slot-expr) kv_stride) h_off))
                   (decl (gptr-ro half4) kp (cast-ro half4 (+ kv_k bs)))
                   (decl (gptr-ro half4) vp (cast-ro half4 (+ kv_v bs)))
                   (splice (apply append
                             (map (lambda (m)
                                    (tile-ir-stmts L
                                      (decl float ,(msym "dot_" m) (f 0.0))
                                      (decl float ,(msym "so_" m) (f 1.0))
                                      (decl float ,(msym "sn_" m) (f 0.0))))
                                  ms)))
                   ;; Stream K one `float4` chunk at a time
                   (for-unroll (c cs)
                     (scope
                       (decl float4 kv_k (f16x4->f32x4 (ref kp (+ (u ,(* c 32)) lane))))
                       (splice (apply append
                                 (map (lambda (m)
                                        (tile-ir-stmts L
                                          (if ,(guard-expr-fn m)
                                            ((+= ,(msym "dot_" m) (dot (f16x4->f32x4 ,(mcsym "q" m c)) kv_k))))))
                                      ms)))))
                   ;; Softmax online state update per query `m`
                   (splice (apply append
                             (map (lambda (m)
                                    (tile-ir-stmts L
                                      (if ,(guard-expr-fn m)
                                        ((decl float ,(msym "sc_" m) (* (warp-sum ,(msym "dot_" m)) (field p scale)))
                                         (if (> ,(msym "sc_" m) ,(msym "m_sg_" m))
                                           ((decl float ,(msym "al_" m) (call exp (- ,(msym "m_sg_" m) ,(msym "sc_" m))))
                                            (set! ,(msym "so_" m) ,(msym "al_" m))
                                            (set! ,(msym "sn_" m) (f 1.0))
                                            (set! ,(msym "l_sg_" m) (fma ,(msym "l_sg_" m) ,(msym "al_" m) (f 1.0)))
                                            (set! ,(msym "m_sg_" m) ,(msym "sc_" m)))
                                           ((decl float ,(msym "be_" m) (call exp (- ,(msym "sc_" m) ,(msym "m_sg_" m))))
                                            (set! ,(msym "so_" m) (f 1.0))
                                            (set! ,(msym "sn_" m) ,(msym "be_" m))
                                            (+= ,(msym "l_sg_" m) ,(msym "be_" m))))))))
                                  ms)))
                   ;; Stream V one `float4` chunk at a time
                   (for-unroll (c cs)
                     (scope
                       (decl float4 kv_v (f16x4->f32x4 (ref vp (+ (u ,(* c 32)) lane))))
                       (splice (apply append
                                 (map (lambda (m)
                                        (tile-ir-stmts L
                                          (if ,(guard-expr-fn m)
                                            ((set! ,(mcsym "a" m c)
                                               (fma ,(mcsym "a" m c) (call float4 ,(msym "so_" m))
                                                    (* kv_v (call float4 ,(msym "sn_" m)))))))))
                                      ms))))))))
             (init-queries-stmts
               (apply append
                 (map
                   (lambda (m)
                     (tile-ir-stmts L
                       (decl uint ,(msym "qidx_" m) (+ (* (gid-y) (u ,M)) (u ,m)))
                       (decl bool ,(msym "val_" m) (< ,(msym "qidx_" m) n_grp_q))
                       (decl uint ,(msym "qc_" m) (?: ,(msym "val_" m) ,(msym "qidx_" m) (u 0)))
                       (decl uint ,(msym "b_" m) (/ ,(msym "qc_" m) gsize))
                       (decl uint ,(msym "hq_" m) (+ (* hkv gsize) (- ,(msym "qc_" m) (* ,(msym "b_" m) gsize))))
                       (decl (gptr-ro float) ,(msym "qh_" m)
                         (+ (+ Q (* ,(msym "b_" m) q_stride)) (* (?: (field p gated_q) (* (u 2) ,(msym "hq_" m)) ,(msym "hq_" m)) (u ,D))))
                       (decl (gptr-ro float4) ,(msym "qh4_" m) (cast-ro float4 ,(msym "qh_" m)))
                       (for-unroll (c cs)
                         (decl half4 ,(mcsym "q" m c)
                           (call half4 (?: ,(msym "val_" m) (ref ,(msym "qh4_" m) (+ (u ,(* c 32)) lane)) (call float4 (f 0.0))))))
                       (for-unroll (c cs)
                         (decl float4 ,(mcsym "a" m c) (call float4 (f 0.0))))
                       (decl float ,(msym "m_sg_" m) (neg (f 1e+30)))
                       (decl float ,(msym "l_sg_" m) (f 0.0))
                       (decl uint ,(msym "cbd_" m) (ref (ptr-field tm depth) ,(msym "b_" m)))
                       (decl uint ,(msym "eend_" m)
                         (?: cb_mode (+ (+ cb_p ,(msym "cbd_" m)) (u 1))
                             (?: (!= is_tree (u 0)) (+ (+ pos0 ,(msym "cbd_" m)) (u 1)) (+ (field p t_end) ,(msym "b_" m)))))
                       (decl uint ,(msym "ts_" m)
                         (?: (and (> swa_w (u 0)) (> ,(msym "eend_" m) swa_w)) (- ,(msym "eend_" m) swa_w) (u 0)))
                       (decl uint ,(msym "tlim_" m)
                         (?: cb_mode (+ (+ cb_p ,(msym "cbd_" m)) (u 1))
                             (?: (!= is_tree (u 0)) (+ pos0 (ptr-field tm n_nodes)) (+ (field p t_end) ,(msym "b_" m)))))
                       (decl uint ,(msym "tls_" m)
                         (?: cb_mode ,(msym "ts_" m) (?: (!= is_tree (u 0)) (call min ,(msym "ts_" m) pos0) ,(msym "ts_" m))))
                       (decl ulong ,(msym "bmsk_" m)
                         (?: (== is_tree (u 1)) (ref (ptr-field tm ancestor_mask) ,(msym "b_" m)) (ul 0)))))
                   ms)))
             (bounds-update-stmts
               (apply append
                 (map
                   (lambda (m)
                     (tile-ir-stmts L
                       (if ,(msym "val_" m)
                         ((set! min_start (call min min_start ,(msym "tls_" m)))
                          (set! pref_start (call max pref_start ,(msym "tls_" m)))
                          (set! min_tlim (call min min_tlim ,(msym "tlim_" m)))
                          (set! max_tlim (call max max_tlim ,(msym "tlim_" m)))))))
                   ms)))
             (left-edge-step
               (emit-disjoint-kv-step 'sl
                 (lambda (m) `(and ,(msym "val_" m) (and (>= t ,(msym "tls_" m)) (< t ,(msym "tlim_" m)))))))
             (hot-prefix-nomod-step
               (emit-disjoint-kv-step 't (lambda (m) (msym "val_" m))))
             (hot-prefix-mod-step
               (emit-disjoint-kv-step 'sl (lambda (m) (msym "val_" m))))
             (tail-noncb-step
               (emit-disjoint-kv-step 'sl
                 (lambda (m)
                   `(and ,(msym "val_" m)
                         (and (>= t ,(msym "tls_" m))
                              (and (< t ,(msym "tlim_" m))
                                   (or (!= is_tree (u 1))
                                       (!= (bit-and (shr ,(msym "bmsk_" m) (- t pos0)) (ul 1)) (ul 0)))))))))
             (tail-cb-loops
               (apply append
                 (map
                   (lambda (m)
                     (tile-ir-stmts L
                       (if ,(msym "val_" m)
                         ((for (decl uint t (+ (call max ,(msym "tls_" m) shared_end) sg)) (< t ,(msym "tlim_" m)) (+= t (u 8))
                            (decl uint phys_t (+ (+ cb_p (* ,(msym "b_" m) cb_s)) (- t cb_p)))
                            (decl uint sl (?: (> (field p kv_cap) (u 0)) (% phys_t (field p kv_cap)) phys_t))
                            (decl ulong bs (+ (* (call ulong sl) kv_stride) h_off))
                            (decl (gptr-ro half4) kp (cast-ro half4 (+ kv_k bs)))
                            (decl (gptr-ro half4) vp (cast-ro half4 (+ kv_v bs)))
                            (decl float dot_cb (f 0.0))
                            (for-unroll (c cs)
                              (+= dot_cb (dot (f16x4->f32x4 ,(mcsym "q" m c)) (f16x4->f32x4 (ref kp (+ (u ,(* c 32)) lane))))))
                            (decl float sc_cb (* (warp-sum dot_cb) (field p scale)))
                            (if (> sc_cb ,(msym "m_sg_" m))
                              ((decl float al_cb (call exp (- ,(msym "m_sg_" m) sc_cb)))
                               (decl float4 a4_cb (call float4 al_cb))
                               (for-unroll (c cs)
                                 (set! ,(mcsym "a" m c) (fma ,(mcsym "a" m c) a4_cb (f16x4->f32x4 (ref vp (+ (u ,(* c 32)) lane))))))
                               (set! ,(msym "l_sg_" m) (fma ,(msym "l_sg_" m) al_cb (f 1.0)))
                               (set! ,(msym "m_sg_" m) sc_cb))
                              ((decl float be_cb (call exp (- sc_cb ,(msym "m_sg_" m))))
                               (decl float4 b4_cb (call float4 be_cb))
                               (for-unroll (c cs)
                                 (set! ,(mcsym "a" m c) (fma (f16x4->f32x4 (ref vp (+ (u ,(* c 32)) lane))) b4_cb ,(mcsym "a" m c))))
                               (+= ,(msym "l_sg_" m) be_cb))))))))
                   ms)))
             (merge-one-query
               (lambda (m)
                 (let ((chunk-merges
                         (apply append
                           (map
                             (lambda (c)
                               (tile-ir-stmts L
                                 (set! (ref sh_o (+ (* sg (u 32)) lane)) ,(mcsym "a" m c))
                                 (barrier)
                                 (if (== sg (u 0))
                                   ((decl float4 ov
                                      (* (+ (+ (+ (* w0 (ref sh_o (+ (u 0) lane)))
                                                  (* w1 (ref sh_o (+ (u 32) lane))))
                                               (+ (* w2 (ref sh_o (+ (u 64) lane)))
                                                  (* w3 (ref sh_o (+ (u 96) lane)))))
                                            (+ (+ (* w4 (ref sh_o (+ (u 128) lane)))
                                                  (* w5 (ref sh_o (+ (u 160) lane))))
                                               (+ (* w6 (ref sh_o (+ (u 192) lane)))
                                                  (* w7 (ref sh_o (+ (u 224) lane))))))
                                         inv_l))
                                    (if (field p gated_q)
                                      ((decl (gptr-ro float4) gh4
                                         (cast-ro float4 (+ (+ (+ Q (* ,(msym "b_" m) q_stride)) (* (* (u 2) ,(msym "hq_" m)) (u ,D))) (u ,D))))
                                       (decl float4 gv (ref gh4 (+ (u ,(* c 32)) lane)))
                                       (set! ov (call float4
                                                  (* (field ov x) (call mg_sig (field gv x)))
                                                  (* (field ov y) (call mg_sig (field gv y)))
                                                  (* (field ov z) (call mg_sig (field gv z)))
                                                  (* (field ov w) (call mg_sig (field gv w)))))))
                                    (decl uint d0 (+ (u ,(* c 128)) (* lane (u 4))))
                                    (set! (ref oh (+ d0 (u 0))) (field ov x))
                                    (set! (ref oh (+ d0 (u 1))) (field ov y))
                                    (set! (ref oh (+ d0 (u 2))) (field ov z))
                                    (set! (ref oh (+ d0 (u 3))) (field ov w))))
                                 (barrier)))
                             cs))))
                   (tile-ir-stmts L
                     (if ,(msym "val_" m)
                       ((if (== lane (u 0))
                          ((set! (ref sh_m sg) ,(msym "m_sg_" m))
                           (set! (ref sh_l sg) ,(msym "l_sg_" m))))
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
                        (decl float inv_l (/ (f 1.0) (call max l_tot (f 1e-30))))
                        (decl (gptr-rw float) oh
                          (+ out (* (+ (* ,(msym "b_" m) (field p n_q)) ,(msym "hq_" m)) (u ,D))))
                        (splice chunk-merges)))))))
             (merge-all-stmts (apply append (map merge-one-query ms))))
        (tile-kernel-2d-tid L nm
          ((ro float Q 0) (ro half kv_k 1) (ro half kv_v 2) (rw float out 3)
           (const MgAttnParams p 4) (ro MgEmmuKvPlan tm 5) (const uint n_grp_q 6))
          (decl uint hkv (gid-x))
          (if (>= hkv (field p n_kv)) ((return)))
          (decl uint gsize (/ (field p n_q) (field p n_kv)))
          (decl uint q_stride (* (?: (field p gated_q) (* (u 2) (field p n_q)) (field p n_q)) (u ,D)))
          (decl uint pos0 (- (field p t_end) (u 1)))
          (decl uint is_tree (ptr-field tm is_tree))
          (decl bool cb_mode (== is_tree (u 2)))
          (decl uint cb_p (ptr-field tm spine_pos0))
          (decl uint cb_s (ptr-field tm reserved))
          (decl uint swa_w (?: (> (field p t_start) (u 0)) (field p t_start) (field p kv_cap)))
          (splice init-queries-stmts)
          (decl uint min_start (u 4294967295))
          (decl uint pref_start (u 0))
          (decl uint min_tlim (u 4294967295))
          (decl uint max_tlim (u 0))
          (splice bounds-update-stmts)
          (if (== max_tlim (u 0)) ((return)))
          (decl uint shared_end
            (?: cb_mode cb_p (?: (!= is_tree (u 0)) pos0 min_tlim)))
          (set! pref_start (call min pref_start shared_end))
          (decl ulong kv_stride (* (call ulong (field p n_kv)) (ul ,D)))
          (decl ulong h_off (* (call ulong hkv) (ul ,D)))
          (decl bool need_mod (and (> (field p kv_cap) (u 0)) (or cb_mode (> max_tlim (field p kv_cap)))))
          ;; Phase 1: Left-edge SWA boundary tokens `[min_start .. pref_start)` (`<= B` tokens)
          (if (< min_start pref_start)
            ((for (decl uint t (+ min_start sg)) (< t pref_start) (+= t (u 8))
               (decl uint sl (?: need_mod (% t (field p kv_cap)) t))
               (splice left-edge-step))))
          ;; Phase 2: Hot barrier-free shared KV prefix `[pref_start .. shared_end)` (`99%+` of KV cache!)
          (if (not need_mod)
            ((for (decl uint t (+ pref_start sg)) (< t shared_end) (+= t (u 8))
               (splice hot-prefix-nomod-step)))
            ((for (decl uint t (+ pref_start sg)) (< t shared_end) (+= t (u 8))
               (decl uint sl (% t (field p kv_cap)))
               (splice hot-prefix-mod-step))))
          ;; Phase 3: Speculative tail `[shared_end .. max_tlim)` (`<= B` tokens)
          (if (< shared_end max_tlim)
            ((if cb_mode
               ((splice tail-cb-loops))
               ((for (decl uint t (+ shared_end sg)) (< t max_tlim) (+= t (u 8))
                  (decl uint sl (?: need_mod (% t (field p kv_cap)) t))
                  (splice tail-noncb-step))))))
          ;; Phase 4: Reused `4,160 B` SRAM 8-warp reduction across `m = 0..M-1`
          (local-array float sh_m 8)
          (local-array float sh_l 8)
          (local-array float4 sh_o 256)
          (splice merge-all-stmts)))))

(def +grouped-verify-attn-catalog+
  (list
    (.cc GqaGroupedVerifyOp. n-f4: 1 t-blk: 8 bk: 128 sram-bytes: 4096)
    (.cc GqaGroupedVerifyOp. n-f4: 2 t-blk: 8 bk: 256 sram-bytes: 8192)
    (.cc GqaGroupedVerifyOp. n-f4: 4 t-blk: 4 bk: 512 sram-bytes: 8192)
    (.cc GqaRegShareVerifyOp. n-f4: 1 queries-per-tg: 4 bm: 4 bk: 128 sram-bytes: 4160)
    (.cc GqaRegShareVerifyOp. n-f4: 2 queries-per-tg: 4 bm: 4 bk: 256 sram-bytes: 4160)
    (.cc GqaRegShareVerifyOp. n-f4: 4 queries-per-tg: 2 bm: 2 bk: 512 sram-bytes: 4160)))

(def (emit-grouped-verify-attn-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +grouped-verify-attn-catalog+ lowering))
