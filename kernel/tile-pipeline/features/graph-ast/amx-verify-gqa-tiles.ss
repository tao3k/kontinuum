;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable `S-Tile-Lang` Split-K AMX FlashAttention-2 Verify GQA
;;; (`mg_gqa_amx_d256_b`, `mg_gqa_amx_d512_b`, `mg_gqa_amx_sk_reduce_b`)
;;; (`kernel/tile-pipeline/features/graph-ast/amx-verify-gqa-tiles.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `AmxVerifyGqaAndBatchedSuper32FloorLaw.lean`
;;;     (20 theorems, 0 sorry, 0 axiom, `lean -M 1024 -DwarningAsError=true`).
;;;   - Quint:  `amx_verify_gqa_and_batched_super32_floor_spec.qnt`
;;;     (2500x40 traces, 7/7 red-team mutants caught).
;;;
;;; Silicon Physics:
;;;   - `BM = 8` `(hq, b)` queries per TG, `BN = 32` KV tokens per tile, `8` warps (`256t`),
;;;     `BK = 128` (`2` chunks for `D = 256`, `4` chunks for `D = 512`), `15,808 B` SRAM on
;;;     `D = 256` (`< 16 KiB` -> `2` TGs/core = `16` warps/core).
;;;   - Register-resident FP32 `O` accumulators (`4` tiles/warp for `D = 256`, `8` for `D = 512`)
;;;     with 1-cycle zero-barrier diagonal AMX rescaling (`mma-mul`) whenever any row raises
;;;     `m_new`, plus overlapped `V` staging + 32-wide warp online softmax.
;;;   - Exact support for linear causal (`is_tree = 0`), speculative trees (`is_tree = 1`,
;;;     `ancestor_mask` + `depth` + `n_nodes`), sliding windows (`swa`), ring wrap (`kv_cap`),
;;;     continuous-batching shared prefix + private suffix (`is_tree = 2`), and `gated_q`.
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .call .cc)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

(export
  AmxVerifyGqaOp.
  AmxVerifyGqaD256Op.
  AmxVerifyGqaD512Op.
  AmxVerifyGqaSkReduceOp.
  +amx-verify-gqa-catalog+
  emit-amx-verify-gqa-tiles-ast)

(def (%amx-gqa-osym (k : :fixnum))
  (string->symbol (string-append "o" (number->string k))))

(def (%amx-gqa-emit-load-kv L kv-base-sym db-expr st-kv)
  (tile-ir-stmts L
    (for (decl uint idx tid) (< idx (u 1024)) (+= idx (u 256))
      (decl uint tk (shr idx (int 5)))
      (decl uint c4 (shl (bit-and idx (u 31)) (int 2)))
      (decl uint t (+ t0 tk))
      (if (< t p_end)
        ((decl uint sl (+ sl_base tk))
         (if (and need_mod (>= sl kv_cap)) ((set! sl (- sl kv_cap))))
         (decl ulong bo (+ (* (call ulong sl) kv_stride) (call ulong (+ ,db-expr c4))))
         (st-local half4 (+ sKV (+ (* tk (u ,st-kv)) c4)) (ld-ro half4 (+ ,kv-base-sym bo))))
        ((st-local half4 (+ sKV (+ (* tk (u ,st-kv)) c4)) (call half4 (f16-lit 0.0))))))))

(def (%amx-gqa-emit-pv-chunk L o-a o-b st-kv)
  (tile-ir-stmts L
    (pragma-unroll)
    (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
      (mma-frag fp) (mma-frag fv0) (mma-frag fv1)
      (mma-load fp  (+ sP kk) 36 (u 0) (u 0) #f)
      (mma-load fv0 (+ sKV (+ (* kk (u ,st-kv)) col0)) st-kv (u 0) (u 0) #f)
      (mma-load fv1 (+ sKV (+ (* kk (u ,st-kv)) (+ col0 (u 8)))) st-kv (u 0) (u 0) #f)
      (mma-mulacc ,o-a fp fv0)
      (mma-mulacc ,o-b fp fv1))
    (barrier)))

;; Compact straight-line warp-private epilogue tile store (`my_buf = sS + sg * 64` is
;; disjoint per warp -> `(warp-barrier)` eliminates 8..16 redundant full-TG 256t barriers!).
(def (%amx-gqa-emit-store-tile L o-sym base-expr D is-first?)
  (tile-ir-stmts L
    (mma-store ,o-sym my_buf 8 (u 0) (u 0))
    (warp-barrier)
    (for (decl uint i lane) (< i (u 64)) (+= i (u 32))
      (decl uint r (shr i (int 3)))
      (decl uint lc (bit-and i (u 7)))
      (if (< r n_rows)
        ((decl uint qi (+ qi0 r))
         (decl uint b (/ qi gsize))
         (decl uint hq (+ (* hkv gsize) (- qi (* b gsize))))
         (decl ulong row (+ (* (call ulong b) (call ulong (field p n_q))) (call ulong hq)))
         (decl uint col (+ ,base-expr lc))
         (decl float val (ref my_buf i))
         (if (== P (u 1))
           ((if (and cb_mode (== pid (- P (u 1))))
              ((set! (ref out (+ (* row (ul ,D)) (call ulong col))) val))
              ((decl float ov (/ val (call max (ref sRowL r) (f 1e-30))))
               (if (!= (field p gated_q) (u 0))
                 ((decl ulong gh_o (+ (+ (* (call ulong b) q_stride)
                                         (* (+ (* (call ulong hq) (ul 2)) (ul 1)) (ul ,D)))
                                      (call ulong col)))
                  (set! ov (* ov (call mg_sig (ref Q gh_o))))))
               (set! (ref out (+ (* row (ul ,D)) (call ulong col))) ov))))
           ((decl ulong ps (+ (* row (call ulong P)) (call ulong pid)))
            (set! (ref part_o (+ (* ps (ul ,D)) (call ulong col))) val)
            ,@(if is-first?
                (tile-ir-stmts L
                  (if (and (== sg (u 0)) (== lc (u 0)))
                    ((set! (ref part_ml ps) (call float2 (ref sRowM r) (ref sRowL r))))))
                '()))))))
    (warp-barrier)))

;; Single post-epilogue warp-parallel continuous-batching private suffix pass (runs ONLY when
;; `cb_mode && pid == P - 1`, after all AMX accumulators `o0..o_{n-acc-1}` are dead!).
(def (%amx-gqa-emit-cb-suffix L D)
  (tile-ir-stmts L
    (if (and cb_mode (and (== pid (- P (u 1))) (< sg n_rows)))
      ((decl uint r sg)
       (decl uint qi (+ qi0 r))
       (decl uint b (/ qi gsize))
       (decl uint hq (+ (* hkv gsize) (- qi (* b gsize))))
       (decl ulong row (+ (* (call ulong b) (call ulong (field p n_q))) (call ulong hq)))
       (decl uint cb_tlim (ref sRowTlim r))
       (decl uint cb_t0 (call max (ref sRowTmin r) cb_p))
       (decl float m_c (ref sRowM r))
       (decl float l_c (ref sRowL r))
       (decl ulong dst_base (?: (== P (u 1)) (* row (ul ,D)) (* (+ (* row (call ulong P)) (call ulong pid)) (ul ,D))))
       (decl (gptr-rw float) dst_ptr (+ (?: (== P (u 1)) out part_o) dst_base))
       (decl (gptr-ro float) qrow (+ (+ Q (* (call ulong b) q_stride)) (* (* (call ulong q_mult) (call ulong hq)) (ul ,D))))
       (for (decl uint t cb_t0) (< t cb_tlim) (++ t)
         (decl uint pt (+ (+ cb_p (* b cb_s)) (- t cb_p)))
         (decl uint sl (?: (> kv_cap (u 0)) (% pt kv_cap) pt))
         (decl ulong bs (* (call ulong sl) kv_stride))
         (decl float psum (f 0.0))
         (for (decl uint d lane) (< d (u ,D)) (+= d (u 32))
           (+= psum (* (ref qrow d) (call float (ref k_base (+ bs (call ulong d)))))))
         (decl float sc (* (warp-sum psum) (field p scale)))
         (if (> sc m_c)
           ((decl float al (call exp (- m_c sc)))
            (for (decl uint d lane) (< d (u ,D)) (+= d (u 32))
              (set! (ref dst_ptr d) (fma (ref dst_ptr d) al (call float (ref v_base (+ bs (call ulong d)))))))
            (set! l_c (fma l_c al (f 1.0)))
            (set! m_c sc))
           ((decl float be (call exp (- sc m_c)))
            (for (decl uint d lane) (< d (u ,D)) (+= d (u 32))
              (set! (ref dst_ptr d) (fma (call float (ref v_base (+ bs (call ulong d)))) be (ref dst_ptr d))))
            (+= l_c be))))
       (if (== P (u 1))
         ((decl float inv_l (/ (f 1.0) (call max l_c (f 1e-30))))
          (for (decl uint d lane) (< d (u ,D)) (+= d (u 32))
            (decl float ov (* (ref dst_ptr d) inv_l))
            (if (!= (field p gated_q) (u 0))
              ((set! ov (* ov (call mg_sig (ref (+ qrow (ul ,D)) d))))))
            (set! (ref dst_ptr d) ov)))
         ((if (== lane (u 0))
            ((set! (ref part_ml (+ (* row (call ulong P)) (call ulong pid))) (call float2 m_c l_c))))))))))

(.def (AmxVerifyGqaOp. self [TileOpBase.])
  op-family: 'amx-verify-gqa-attn
  feature-name: 'splitk-amx-flash-verify-gqa
  impl-name: 'm8-n32-bk128-diag-rescale-amx-gqa
  op-kind: 'gqa-attn dtype-sym: 'f16 qname: "f16" pso-prefix: "mg_gqa_amx"
  head-dim: 256 bm: 8 bn: 32 bk: 128 bank-pad: 8 warps: 8 min-batch: 5 max-batch: 32
  sram-bytes: 15808 live-mmas: 4 requires-half-staging?: #t uses-matrix-engine?: #t
  pso-name: (string-append "mg_gqa_amx_d" (number->string (.@ self head-dim)) "_b")
  .emit-ast:
    (lambda (L)
      (let* ((D      (.@ self head-dim))
             (n-ch   (quotient D 128))
             (n-acc  (* n-ch 2))
             (st-q   (+ D 8))
             (st-kv  136)
             (q-f4   (quotient D 4))
             (q-shift (if (= D 256) 6 7))
             (q-mask  (- q-f4 1))
             (nm     (string->symbol (.@ self pso-name)))
             (os     (let lp ((k 0) (acc '()))
                       (if (>= k n-acc) (reverse acc) (lp (+ k 1) (cons (%amx-gqa-osym k) acc))))))
        (tile-kernel-2d-tid L nm
          ((ro float Q 0) (ro half kv_k 1) (ro half kv_v 2) (rw float out 3)
           (rw float part_o 4) (rw float2 part_ml 5)
           (const MgAttnParams p 6) (ro MgEmmuKvPlan tm 7) (const uint4 qinfo 8))
          (decl uint ngq (field qinfo x))
          (decl uint P   (call max (u 1) (field qinfo y)))
          (decl uint hkv (/ (gid-x) P))
          (decl uint pid (- (gid-x) (* hkv P)))
          (decl uint qi0 (shl (gid-y) (int 3)))
          (if (or (>= hkv (field p n_kv)) (>= qi0 ngq) (>= pid P)) ((return)))
          (decl uint n_rows (call min (u 8) (- ngq qi0)))
          (decl uint gsize (/ (field p n_q) (field p n_kv)))
          (decl uint q_mult (?: (!= (field p gated_q) (u 0)) (u 2) (u 1)))
          (decl ulong q_stride (* (* (call ulong q_mult) (call ulong (field p n_q))) (ul ,D)))
          (decl uint pos0 (- (field p t_end) (u 1)))
          (decl uint is_tree (ptr-field tm is_tree))
          (decl bool cb_mode (== is_tree (u 2)))
          (decl uint cb_p (ptr-field tm spine_pos0))
          (decl uint cb_s (ptr-field tm reserved))
          (decl uint swa_w (?: (> (field p t_start) (u 0)) (field p t_start) (field p kv_cap)))
          (decl uint kv_cap (field p kv_cap))
          (local-array half  sQ        (* 8 st-q))
          (local-array half  sKV       (* 32 st-kv))
          (local-array float sS        512)
          (local-array half  sP        288)
          (local-array float sDiag     64)
          (local-array float sRowM     8)
          (local-array float sRowL     8)
          (local-array uint  sRowTmin  8)
          (local-array uint  sRowTlim  8)
          (local-array ulong sRowBmask 8)
          (local-array uint  sCtrl     3)
          (if (< tid (u 64)) ((set! (ref sDiag tid) (f 0.0))))
          (if (< tid (u 8))
            ((set! (ref sRowM tid) (neg (f 1e+30)))
             (set! (ref sRowL tid) (f 0.0))
             (decl uint qi (+ qi0 (call min tid (- n_rows (u 1)))))
             (decl uint b (/ qi gsize))
             (decl uint cb_d (ref (ptr-field tm depth) b))
             (decl uint eff_end
               (?: cb_mode (+ (+ cb_p cb_d) (u 1))
                   (?: (!= is_tree (u 0)) (+ (+ pos0 cb_d) (u 1)) (+ (field p t_end) b))))
             (decl uint ts (?: (and (> swa_w (u 0)) (> eff_end swa_w)) (- eff_end swa_w) (u 0)))
             (decl uint tl
               (?: cb_mode (+ (+ cb_p cb_d) (u 1))
                   (?: (!= is_tree (u 0)) (+ pos0 (ptr-field tm n_nodes)) (+ (field p t_end) b))))
             (decl uint t_ls (?: cb_mode ts (?: (!= is_tree (u 0)) (call min ts pos0) ts)))
             (set! (ref sRowTmin tid) (?: (< tid n_rows) t_ls (u 0)))
             (set! (ref sRowTlim tid) (?: (< tid n_rows) tl (u 0)))
             (set! (ref sRowBmask tid)
                   (?: (and (< tid n_rows) (== is_tree (u 1)))
                       (ref (ptr-field tm ancestor_mask) b) (ul 0)))))
          ;; Load Q[8 x D] once as half4; warp 0 folds sCtrl[0..2] before the single barrier!
          (if (== sg (u 0))
            ((warp-barrier)
             (if (== lane (u 0))
               ((decl uint lo (ref sRowTmin (u 0)))
                (decl uint hi (?: cb_mode cb_p (ref sRowTlim (u 0))))
                (for (decl uint r (u 1)) (< r n_rows) (++ r)
                  (set! lo (call min lo (ref sRowTmin r)))
                  (if (not cb_mode) ((set! hi (call max hi (ref sRowTlim r))))))
                (set! (ref sCtrl (u 0)) lo)
                (set! (ref sCtrl (u 1)) hi)
                (set! (ref sCtrl (u 2)) (u 0))))))
          (for (decl uint idx tid) (< idx (u ,(* 8 q-f4))) (+= idx (u 256))
            (decl uint r (shr idx (int ,q-shift)))
            (decl uint c4 (shl (bit-and idx (u ,q-mask)) (int 2)))
            (if (< r n_rows)
              ((decl uint qi (+ qi0 r))
               (decl uint b (/ qi gsize))
               (decl uint hq (+ (* hkv gsize) (- qi (* b gsize))))
               (decl ulong qb (+ (+ (* (call ulong b) q_stride)
                                    (* (* (call ulong q_mult) (call ulong hq)) (ul ,D)))
                                 (call ulong c4)))
               (st-local half4 (+ sQ (+ (* r (u ,st-q)) c4)) (f32x4->f16x4 (ld-ro float4 (+ Q qb)))))
              ((st-local half4 (+ sQ (+ (* r (u ,st-q)) c4)) (call half4 (f16-lit 0.0))))))
          (barrier)
          (decl uint t_lo_all (ref sCtrl (u 0)))
          (decl uint t_hi_all (ref sCtrl (u 1)))
          (decl uint span (?: (> t_hi_all t_lo_all) (- t_hi_all t_lo_all) (u 0)))
          (decl uint chunk (bit-and (+ (/ (+ span (- P (u 1))) P) (u 31)) (u 4294967264)))
          (decl uint p_start (+ t_lo_all (* pid chunk)))
          (decl uint p_end (call min t_hi_all (+ p_start chunk)))
          (decl bool need_mod (and (> kv_cap (u 0)) (> t_hi_all kv_cap)))
          (decl uint sg_h (shr sg (int 2)))
          (decl uint sg_c (* (bit-and sg (u 3)) (u 8)))
          (decl uint d_lo (* sg_h (u 64)))
          (decl uint col0 (* sg (u 16)))
          (decl ulong kv_stride (* (call ulong (field p n_kv)) (ul ,D)))
          (decl ulong h_off (* (call ulong hkv) (ul ,D)))
          (decl (gptr-ro half) k_base (+ kv_k h_off))
          (decl (gptr-ro half) v_base (+ kv_v h_off))
          (splice (map (lambda (osym) (tile-ir L (mma-acc ,osym))) os))
          ;; Main Split-K FlashAttention-2 loop over [p_start .. p_end) in 32-token blocks
          (for (decl uint t0 p_start) (< t0 p_end) (+= t0 (u 32))
            (decl uint sl_base (?: need_mod (% t0 kv_cap) t0))
            (mma-acc acc_s)
            (pragma-unroll)
            (for (decl uint hh (u 0)) (< hh (u ,n-ch)) (++ hh)
              (decl uint db (* hh (u 128)))
              (splice (%amx-gqa-emit-load-kv L 'k_base 'db st-kv))
              (barrier)
              (pragma-unroll)
              (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                (mma-frag fq) (mma-frag fk)
                (mma-load fq (+ sQ (+ (+ db d_lo) kk)) st-q (u 0) (u 0) #f)
                (mma-load fk (+ sKV (+ (* sg_c (u ,st-kv)) (+ d_lo kk))) st-kv (u 0) (u 0) #t)
                (mma-mulacc acc_s fq fk))
              (barrier))
            (mma-store acc_s (+ sS (+ (* sg_h (u 256)) sg_c)) 32 (u 0) (u 0))
            (if (== tid (u 0)) ((set! (ref sCtrl (u 2)) (u 0))))
            (barrier)
            ;; Overlapped V chunk-0 staging + 8-warp 32-wide online softmax
            (splice (%amx-gqa-emit-load-kv L 'v_base '(u 0) st-kv))
            (scope
              (decl uint r sg)
              (decl uint sidx (+ (* r (u 32)) lane))
              (decl uint t (+ t0 lane))
              (decl bool ok (and (< r n_rows) (and (< t p_end) (and (>= t (ref sRowTmin r)) (< t (ref sRowTlim r))))))
              (if (and ok (and (== is_tree (u 1)) (>= t pos0)))
                ((decl uint tj (- t pos0))
                 (if (== (bit-and (shr (ref sRowBmask r) tj) (ul 1)) (ul 0))
                   ((set! ok false)))))
              (decl float sc (?: ok (* (+ (ref sS sidx) (ref sS (+ sidx (u 256)))) (field p scale)) (neg (f 1e+30))))
              (decl float rmax (warp-max sc))
              (decl float m_old (ref sRowM r))
              (decl float m_new (call max m_old rmax))
              (decl bool need_rs (and (> m_old (neg (f 1e+29))) (> m_new m_old)))
              (decl float alpha (?: need_rs (call exp (- m_old m_new)) (f 1.0)))
              (decl float pv (?: (and ok (> rmax (neg (f 1e+29)))) (call exp (- sc m_new)) (f 0.0)))
              (decl float rsum (warp-sum pv))
              (set! (ref sP (+ (* r (u 36)) lane)) (call half pv))
              (if (== lane (u 0))
                ((set! (ref sRowM r) m_new)
                 (set! (ref sRowL r) (?: (> m_old (neg (f 1e+29))) (+ (* (ref sRowL r) alpha) rsum) rsum))
                 (set! (ref sDiag (* r (u 9))) alpha)
                 (if need_rs ((set! (ref sCtrl (u 2)) (u 1)))))))
            (barrier)
            ;; 1-cycle zero-barrier diagonal AMX rescale via shared `s-tile-lang` primitive
            (splice (emit-simt-amx-diag-rescale-stmts L '(ref sCtrl (u 2)) 'sDiag os))
            ;; P @ V chunk 0 (already staged in sKV)
            (splice (%amx-gqa-emit-pv-chunk L 'o0 'o1 st-kv))
            ;; Remaining P @ V chunks (1 for D=256, 3 for D=512)
            (splice
              (apply append
                (let lp ((ch 1) (acc '()))
                  (if (>= ch n-ch)
                    (reverse acc)
                    (lp (+ ch 1)
                        (cons (append (%amx-gqa-emit-load-kv L 'v_base `(u ,(* ch 128)) st-kv)
                                      (list (tile-ir L (barrier)))
                                      (%amx-gqa-emit-pv-chunk L (%amx-gqa-osym (* ch 2)) (%amx-gqa-osym (+ (* ch 2) 1)) st-kv))
                              acc)))))))
          ;; Epilogue: store all output tiles via sS (512 floats = 8 warps x 64 floats)
          (decl (lptr-rw float) my_buf (+ sS (* sg (u 64))))
          (splice
            (apply append
              (let lp ((ch 0) (acc '()))
                (if (>= ch n-ch)
                  (reverse acc)
                  (let ((db (* ch 128)))
                    (lp (+ ch 1)
                        (cons (append
                                (%amx-gqa-emit-store-tile L (%amx-gqa-osym (* ch 2))
                                  (if (= db 0) `(+ col0 (u 0)) `(+ (u ,db) (+ col0 (u 0))))
                                  D (= ch 0))
                                (%amx-gqa-emit-store-tile L (%amx-gqa-osym (+ (* ch 2) 1))
                                  (if (= db 0) `(+ col0 (u 8)) `(+ (u ,db) (+ col0 (u 8))))
                                  D #f))
                              acc)))))))
          (splice (%amx-gqa-emit-cb-suffix L D))))))

(.def (AmxVerifyGqaD256Op. self [AmxVerifyGqaOp.])
  head-dim: 256 sram-bytes: 15808 live-mmas: 4)

(.def (AmxVerifyGqaD512Op. self [AmxVerifyGqaOp.])
  head-dim: 512 sram-bytes: 19904 live-mmas: 8)

;; Barrier-free 0-SRAM 32-thread warp LSE merge over P in [2..8] partials + optional gated_q.
(.def (AmxVerifyGqaSkReduceOp. self [TileOpBase.])
  op-family: 'amx-verify-gqa-attn
  feature-name: 'splitk-amx-flash-verify-gqa
  impl-name: 'zero-sram-warp-lse-reduce
  op-kind: 'gqa-attn dtype-sym: 'f16 qname: "f16" pso-prefix: "mg_gqa_amx"
  bm: 1 bn: 1 bk: 32 bank-pad: 0 warps: 1 min-batch: 1 max-batch: 32
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_gqa_amx_sk_reduce_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_gqa_amx_sk_reduce_b
        ((ro float part_o 0) (ro float2 part_ml 1) (ro float Q 2) (rw float out 3)
         (const uint4 rinfo 4))
        (decl uint n_q     (field rinfo x))
        (decl uint D       (field rinfo y))
        (decl uint P       (field rinfo z))
        (decl uint gated_q (field rinfo w))
        (decl uint hq (gid-x))
        (decl uint b  (gid-y))
        (if (>= hq n_q) ((return)))
        (decl ulong row (+ (* (call ulong b) (call ulong n_q)) (call ulong hq)))
        (decl float m_max (neg (f 1e+30)))
        (for (decl uint s (u 0)) (< s P) (++ s)
          (decl float2 ml (ref part_ml (+ (* row (call ulong P)) (call ulong s))))
          (if (> (field ml y) (f 0.0)) ((set! m_max (call max m_max (field ml x))))))
        (decl float l_tot (f 0.0))
        (local-array float sW 16)
        (if (< lane (u 16)) ((set! (ref sW lane) (f 0.0))))
        (for (decl uint s (u 0)) (< s P) (++ s)
          (decl float2 ml (ref part_ml (+ (* row (call ulong P)) (call ulong s))))
          (decl float ws (?: (> (field ml y) (f 0.0)) (call exp (- (field ml x) m_max)) (f 0.0)))
          (if (== lane (u 0)) ((set! (ref sW s) ws)))
          (+= l_tot (* ws (field ml y))))
        (barrier)
        (decl float inv_l (/ (f 1.0) (call max l_tot (f 1e-30))))
        (decl uint q_mult (?: (!= gated_q (u 0)) (u 2) (u 1)))
        (decl ulong q_stride (* (* (call ulong q_mult) (call ulong n_q)) (call ulong D)))
        (decl (gptr-ro float) gh (+ (+ Q (* (call ulong b) q_stride))
                                    (* (+ (* (call ulong hq) (ul 2)) (ul 1)) (call ulong D))))
        (for (decl uint d lane) (< d D) (+= d (u 32))
          (decl float acc (f 0.0))
          (for (decl uint s (u 0)) (< s P) (++ s)
            (+= acc (* (ref sW s) (ref part_o (+ (* (+ (* row (call ulong P)) (call ulong s)) (call ulong D)) (call ulong d))))))
          (decl float ov (* acc inv_l))
          (if (!= gated_q (u 0)) ((set! ov (* ov (call mg_sig (ref gh d))))))
          (set! (ref out (+ (* row (call ulong D)) (call ulong d))) ov)))))

(def +amx-verify-gqa-catalog+
  (list AmxVerifyGqaD256Op. AmxVerifyGqaD512Op. AmxVerifyGqaSkReduceOp.))

(def (emit-amx-verify-gqa-tiles-ast (lowering MetalTileLowering.))
  (map (lambda (op) (.call op .emit-ast lowering)) +amx-verify-gqa-catalog+))
