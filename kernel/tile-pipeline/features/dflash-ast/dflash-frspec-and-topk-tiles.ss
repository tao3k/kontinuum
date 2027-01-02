;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable `DFlash` FR-Spec LM-Head Scoring, Q4_0_GPU Packing,
;;; & Parallel Block Top-K/Entropy Reduction Micro-Kernels
;;; (`kernel/tile-pipeline/features/dflash-ast/dflash-frspec-and-topk-tiles.ss`).
;;;
;;; Re-exported transparently by `dflash-block-diffusion-tiles.ss`.
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles
        "./dflash-topk-reduce-tiles.ss")

(export
  DFlashFrSpecBlockScoreOp.
  DFlashFrSpecBlockCoalescedOp.
  DFlashFrSpecPackQ4GpuOp.
  DFlashFrSpecPackQ6KToQ4GpuOp.
  DFlashBlockTopKEntropyOp.
  DFlashBlockTopKSplitKOp.
  DFlashBlockTopKMergeOp.
  DFlashFrSpecQ4GpuTop2Op.
  DFlashFrSpecQ4GpuTop2MergeOp.)

(def (%df-sym . parts)
  (string->symbol
    (apply string-append
           (map (lambda (p) (if (number? p) (number->string p) (if (symbol? p) (symbol->string p) p)))
                parts))))

(def (%df-iota n)
  (let lp ((i 0) (acc '()))
    (if (fx= i n) (reverse acc) (lp (fx+ i 1) (cons i acc)))))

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
      (let* ((nm  (string->symbol (.@ self pso-name)))
             (dt  (.@ self dtype-sym))
             (rs4 (%df-iota 4))
             (rs8 (%df-iota 8))
             (rs  (%df-iota 16))
             (emit-sa-fma
               (lambda (rlist)
                 (map (lambda (r)
                        `(set! ,(%df-sym "a" r) (fma w (ref sA (+ (shl (u ,r) (int 5)) lane)) ,(%df-sym "a" r))))
                      rlist)))
             (emit-q4-0-zb-loop
               (lambda (rlist)
                 (tile-ir-stmts L
                   (for (decl uint b blk0) (< b nb) (+= b (u 16))
                     (decl (gptr-ro uchar) bp (+ wrow (* (call ulong b) (ul 18))))
                     (decl float d (ld-f16 bp))
                     (decl (gptr-ro uchar) qp (+ (+ bp (u 2)) off))
                     (decl ushort q0 (ld-ro ushort qp))
                     (decl ushort q1 (ld-ro ushort (+ qp (u 2))))
                     (decl ushort q2 (ld-ro ushort (+ qp (u 4))))
                     (decl ushort q3 (ld-ro ushort (+ qp (u 6))))
                     (decl float4 w0 (* d (call float4
                                            (call float (- (call int (bit-and q0 (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q0 (u 8)) (u 15))) (int 8)))
                                            (call float (- (call int (bit-and q1 (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q1 (u 8)) (u 15))) (int 8))))))
                     (decl float4 w1 (* d (call float4
                                            (call float (- (call int (bit-and q2 (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q2 (u 8)) (u 15))) (int 8)))
                                            (call float (- (call int (bit-and q3 (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q3 (u 8)) (u 15))) (int 8))))))
                     (decl float4 w2 (* d (call float4
                                            (call float (- (call int (bit-and (shr q0 (u 4)) (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q0 (u 12)) (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q1 (u 4)) (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q1 (u 12)) (u 15))) (int 8))))))
                     (decl float4 w3 (* d (call float4
                                            (call float (- (call int (bit-and (shr q2 (u 4)) (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q2 (u 12)) (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q3 (u 4)) (u 15))) (int 8)))
                                            (call float (- (call int (bit-and (shr q3 (u 12)) (u 15))) (int 8))))))
                     (decl (gptr-ro float) xbp (+ X (call ulong (+ (* b (u 32)) off))))
                     (for-unroll (r rlist)
                       (scope
                         (decl (gptr-ro float) xr (+ xbp (* (call ulong (call min (u ,r) bdm1)) (call ulong H))))
                         (+= ,(%df-sym "a" r)
                             (+ (+ (dot w0 (ld-ro float4 xr)) (dot w1 (ld-ro float4 (+ xr (u 4)))))
                                (+ (dot w2 (ld-ro float4 (+ xr (u 16)))) (dot w3 (ld-ro float4 (+ xr (u 20)))))))))))))
             (emit-q8-0-zb-loop
               (lambda (rlist)
                 (tile-ir-stmts L
                   (for (decl uint b blk0) (< b nb) (+= b (u 8))
                     (decl (gptr-ro uchar) bp (+ wrow (* (call ulong b) (ul 34))))
                     (decl float d (ld-f16 bp))
                     (decl float4 w0 (* d ,(.call L .ld-packed-s8x4-f32 '(+ bp (+ (u 2) off)))))
                     (decl float4 w1 (* d ,(.call L .ld-packed-s8x4-f32 '(+ bp (+ (u 6) off)))))
                     (decl (gptr-ro float) xbp (+ X (call ulong (+ (* b (u 32)) off))))
                     (for-unroll (r rlist)
                       (scope
                         (decl (gptr-ro float) xr (+ xbp (* (call ulong (call min (u ,r) bdm1)) (call ulong H))))
                         (+= ,(%df-sym "a" r)
                             (+ (dot w0 (ld-ro float4 xr)) (dot w1 (ld-ro float4 (+ xr (u 4))))))))))))
             (emit-q6k-sb-loop
               (lambda (rlist)
                 (tile-ir-stmts L
                   (for (decl uint sb (u 0)) (< sb nb) (++ sb)
                     (decl (gptr-ro uchar) p (+ wrow (* (call ulong sb) (ul 210))))
                     (decl (gptr-ro float) xbp (+ X (call ulong (+ (* sb (u 256)) (+ (* hi_i (u 128)) off)))))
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
                     (for-unroll (r rlist)
                       (scope
                         (decl (gptr-ro float) xr (+ xbp (* (call ulong (call min (u ,r) bdm1)) (call ulong H))))
                         (+= ,(%df-sym "a" r)
                             (+ (+ (dot w0 (ld-ro float2 xr)) (dot w1 (ld-ro float2 (+ xr (u 32)))))
                                (+ (dot w2 (ld-ro float2 (+ xr (u 64)))) (dot w3 (ld-ro float2 (+ xr (u 96))))))))))))))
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
             (decl uint bdm1 (?: (> Bd (u 0)) (- Bd (u 1)) (u 0)))
             (if (<= Bd (u 8))
               ((if (!= valid_s (u 0))
                  ((decl uint blk0 (shr lane (int 1)))
                   (decl uint off (* (bit-and lane (u 1)) (u 8)))
                   (if (<= Bd (u 4))
                     ((splice (emit-q4-0-zb-loop rs4)))
                     ((splice (emit-q4-0-zb-loop rs8)))))))
               ((decl uint l16 (bit-and lane (u 15)))
                (decl uint hi  (shr lane (int 4)))
                (decl uint r0  (shr tid (int 5)))
                (decl uint c0  (bit-and tid (u 31)))
                (for (decl uint b (u 0)) (< b nb) (++ b)
                  (decl uint k0 (shl b (int 5)))
                  (set! (ref sA tid) (ref X (+ (* (call ulong r0) (call ulong H)) (call ulong (+ k0 c0)))))
                  (set! (ref sA (+ tid (u 256))) (?: (< (+ r0 (u 8)) Bd) (ref X (+ (* (call ulong (+ r0 (u 8))) (call ulong H)) (call ulong (+ k0 c0)))) (f 0.0)))
                  (barrier)
                  (if (!= valid_s (u 0))
                    ((decl (gptr-ro uchar) bp (+ wrow (* (call ulong b) (ul 18))))
                     (decl float d (ld-f16 bp))
                     (decl uint qb (call uint (ref bp (+ (u 2) l16))))
                     (decl uint qn (?: (== hi (u 0)) (bit-and qb (u 15)) (shr qb (u 4))))
                     (decl float w (* (call float (- (call int qn) (int 8))) d))
                     (splice (emit-sa-fma rs))))
                  (barrier)))))
            ((if-compile (eq? dt 'q8_0)
               ((local-array float sA 512)
                (decl uint nb (shr H (int 5)))
                (decl ulong rb (* (call ulong nb) (ul 34)))
                (decl (gptr-ro uchar) wrow (+ W_lm (* (call ulong tok) rb)))
                (decl uint bdm1 (?: (> Bd (u 0)) (- Bd (u 1)) (u 0)))
                (if (<= Bd (u 8))
                  ((if (!= valid_s (u 0))
                     ((decl uint blk0 (shr lane (int 2)))
                      (decl uint off (* (bit-and lane (u 3)) (u 8)))
                      (if (<= Bd (u 4))
                        ((splice (emit-q8-0-zb-loop rs4)))
                        ((splice (emit-q8-0-zb-loop rs8)))))))
                  ((decl uint r0 (shr tid (int 5)))
                   (decl uint c0 (bit-and tid (u 31)))
                   (for (decl uint b (u 0)) (< b nb) (++ b)
                     (decl uint k0 (shl b (int 5)))
                     (set! (ref sA tid) (ref X (+ (* (call ulong r0) (call ulong H)) (call ulong (+ k0 c0)))))
                     (set! (ref sA (+ tid (u 256))) (?: (< (+ r0 (u 8)) Bd) (ref X (+ (* (call ulong (+ r0 (u 8))) (call ulong H)) (call ulong (+ k0 c0)))) (f 0.0)))
                     (barrier)
                     (if (!= valid_s (u 0))
                       ((decl (gptr-ro uchar) bp (+ wrow (* (call ulong b) (ul 34))))
                        (decl float d (ld-f16 bp))
                        (decl float w (* (call float (ref (cast-ro char (+ bp (u 2))) lane)) d))
                        (splice (emit-sa-fma rs))))
                     (barrier)))))
               ((decl uint nb (shr H (int 8)))
                (decl ulong rb (* (call ulong nb) (ul 210)))
                (decl (gptr-ro uchar) wrow (+ W_lm (* (call ulong tok) rb)))
                (decl uint hi_i (shr lane (int 4)))
                (decl uint l16  (bit-and lane (u 15)))
                (decl uint off  (* l16 (u 2)))
                (decl uint is   (shr l16 (int 3)))
                (decl uint bdm1 (?: (> Bd (u 0)) (- Bd (u 1)) (u 0)))
                (if (!= valid_s (u 0))
                  ((if (<= Bd (u 8))
                     ((splice (emit-q6k-sb-loop rs8)))
                     ((splice (emit-q6k-sb-loop rs))))))))))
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
           (const uint K_fr 3) (const uint H 4) (const uint tn_base 5))
          (decl uint tn (+ tn_base (gid-x)))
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
           (const uint K_fr 3) (const uint H 4) (const uint tn_base 5))
          (decl uint tn (+ tn_base (gid-x)))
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
          ;; Dequantize `32 x 64` Q6_K tile into SRAM `sW[r * 64 + c]`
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
          ;; Compute 64 Q4_0 block scales (`2` 32-col blocks x `32` rows) & emit `ws`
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
          ;; Quantize & pack K-major `Q4_0_GPU` nibbles (exact `DFlashFrSpecPackQ4GpuOp.` layout)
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

