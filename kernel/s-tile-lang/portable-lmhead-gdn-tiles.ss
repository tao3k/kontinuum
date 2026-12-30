;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Portable Pure-Scheme `s-tile-lang` Single-Pass `M=5..24` INT8 Tensor Core
;;; `Q6_K` Fused-Argmax LM-Head, `M=24` Single-Pass Router, & Speculative /
;;; Vectorized `EMMU` FP16-Store `GDN` (`kernel/s-tile-lang/portable-lmhead-gdn-tiles.ss`,
;;; `REQ-EDVM-85`).
;;;
;;; Strictly ZERO raw vendor GPU/C tokens (`STileLangNoCEscapeContract.` clean!):
;;;   1. `kont_stile_tc_int8_lmhead_q6k_argmax_f32`: exact `Q6_K` `q-32 in [-32..31]`
;;;      INT8 `m16n8k32` with exact 16-elem `sc[0..15]` split-K16 MMA and fused
;;;      256-block grid-stride argmax epilogue (eliminates `23.8 MB` logits write
;;;      and `VCE-2` multi-pass overhead at `M = 5..24`, `100%` literal `0-ULP`!).
;;;   2. `kont_stile_router_logits_m24_f32`: single-pass `M=1..24` Fused Router
;;;      + Shared-Expert Gate (eliminates `gy16 = 2` duplicate read at `B = 17..24`).
;;;   3. `kont_stile_gdn_state_multisess_spec_f16store_f32`: `K`-fold register-
;;;      resident `EMMU` FP16-Store / FP32-Acc speculative GDN writing per-step
;;;      FP16 snapshots to `GdnSlots[b*K + k]` (unlocks `B=6xK=4=24` & `B=8xK=3=24`!).

(import (only-in :clan/poo/object .call)
        "./syntax.ss"
        "./no-c-escape-contract.ss")

(export emit-portable-lmhead-q6k-tc-unit
        emit-portable-emmu-fp16-gdn-spec-unit)

(declare (block) (standard-bindings) (extended-bindings))

(def (%emit-warp-sum L sym) => :list
  (map (lambda (d) (tile-ir L (set! ,sym (fadd-rn-op ,sym (warp-down ,sym (u ,d))))))
       '(16 8 4 2 1)))

(def (%decl-12 L syms) => :list
  (map (lambda (s) (tile-ir L (decl float ,s (f 0.0)))) syms))

(def %lm-accs '(a00 a01 a02 a03 a10 a11 a12 a13 a20 a21 a22 a23 a30 a31 a32 a33))

;; Exact 16-element-scale `Q6_K` INT8 MMA slice:
;; `k=0..15` via `(a0, a1, 0, 0)` scaled by `s0_lo / s1_lo`,
;; `k=16..31` via `(0, 0, a2, a3)` scaled by `s0_hi / s1_hi`.
(def (%emit-q6k-tc-slice L blk-expr m-slice c0 c1 c2 c3) => :list
  (let* ((mbase (fx* m-slice 8))
         (body
           (tile-ir-stmts L
             (decl uint mb (+ (u ,mbase) gid4))
             (decl uint b0 (u 0)) (decl uint b1 (u 0))
             (when (< mb rows)
               (decl ulong qb (* (+ (* (call ulong (+ p0 mb)) (call ulong nq8)) (call ulong ,blk-expr)) (call ulong (u 10))))
               (set! b0 (cast uint (ldg (+ Q8 (+ qb (call ulong tid4))))))
               (set! b1 (cast uint (ldg (+ Q8 (+ qb (call ulong (+ tid4 (u 4)))))))))
             (decl int d0 (int 0)) (decl int d1 (int 0)) (decl int d2 (int 0)) (decl int d3 (int 0))
             (decl uint z0 (u 0))
             (mma-s8-m16n8k32 d0 d1 d2 d3 a0 a1 z0 z0 b0 b1 d0 d1 d2 d3)
             (decl int e0 (int 0)) (decl int e1 (int 0)) (decl int e2 (int 0)) (decl int e3 (int 0))
             (mma-s8-m16n8k32 e0 e1 e2 e3 z0 z0 a2 a3 b0 b1 e0 e1 e2 e3)
             (decl uint m0 (+ (u ,mbase) (shl tid4 (u 1))))
             (decl uint m1 (+ m0 (u 1)))
             (decl float dx0 (?: (< m0 rows) (int-bits->f32 (ldg (+ Q8 (+ (* (+ (* (call ulong (+ p0 m0)) (call ulong nq8)) (call ulong ,blk-expr)) (call ulong (u 10))) (u 8))))) (f 0.0)))
             (decl float dx1 (?: (< m1 rows) (int-bits->f32 (ldg (+ Q8 (+ (* (+ (* (call ulong (+ p0 m1)) (call ulong nq8)) (call ulong ,blk-expr)) (call ulong (u 10))) (u 8))))) (f 0.0)))
             (set! ,c0 (fadd-rn-op ,c0 (fadd-rn-op (* (* s0_lo dx0) (cast float d0)) (* (* s0_hi dx0) (cast float e0)))))
             (set! ,c1 (fadd-rn-op ,c1 (fadd-rn-op (* (* s0_lo dx1) (cast float d1)) (* (* s0_hi dx1) (cast float e1)))))
             (set! ,c2 (fadd-rn-op ,c2 (fadd-rn-op (* (* s1_lo dx0) (cast float d2)) (* (* s1_hi dx0) (cast float e2)))))
             (set! ,c3 (fadd-rn-op ,c3 (fadd-rn-op (* (* s1_lo dx1) (cast float d3)) (* (* s1_hi dx1) (cast float e3))))))))
    (if (fx= m-slice 0)
      (list (cons 'scope body))
      (tile-ir-stmts L (when (> rows (u ,mbase)) ,@body)))))

(def (%emit-q6k-quarter L q0-lo q1-lo q0-hi q1-hi sc-idx-lo sc-idx-hi blk-expr) => :list
  (tile-ir-stmts L
    (scope
      (decl uint a0 (call kont_st_q6_sub32 ,q0-lo))
      (decl uint a1 (call kont_st_q6_sub32 ,q1-lo))
      (decl uint a2 (call kont_st_q6_sub32 ,q0-hi))
      (decl uint a3 (call kont_st_q6_sub32 ,q1-hi))
      (decl float s0_lo (* d0w (call kont_st_s8_byte ,(if (fx< sc-idx-lo 4) 'sc0_0 'sc0_1) (u ,(fxand sc-idx-lo 3)))))
      (decl float s0_hi (* d0w (call kont_st_s8_byte ,(if (fx< sc-idx-hi 4) 'sc0_0 'sc0_1) (u ,(fxand sc-idx-hi 3)))))
      (decl float s1_lo (* d1w (call kont_st_s8_byte ,(if (fx< sc-idx-lo 4) 'sc1_0 'sc1_1) (u ,(fxand sc-idx-lo 3)))))
      (decl float s1_hi (* d1w (call kont_st_s8_byte ,(if (fx< sc-idx-hi 4) 'sc1_0 'sc1_1) (u ,(fxand sc-idx-hi 3)))))
      (decl uint blk_q ,blk-expr)
      ,@(%emit-q6k-tc-slice L 'blk_q 0 'a00 'a01 'a02 'a03)
      ,@(%emit-q6k-tc-slice L 'blk_q 1 'a10 'a11 'a12 'a13)
      ,@(%emit-q6k-tc-slice L 'blk_q 2 'a20 'a21 'a22 'a23)
      ,@(%emit-q6k-tc-slice L 'blk_q 3 'a30 'a31 'a32 'a33))))

;; Warp-0 fused 16-row max reduction over `gid4 in 0..7` (deltas 16, 8, 4; ITS-safe!)
;; Peer-only `sh_red` (`4 * 384 = 1,536` floats = `6 KiB` for `M = 1..32`, ZERO extra barriers!).
(def (%emit-argmax-epilogue-slice L ms c0 c1 c2 c3 bv0 bi0 bv1 bi1) => :list
  (let* ((mb (fx* ms 8)) (soff (fx* ms 384))
         (body
           (tile-ir-stmts L
             (decl uint lb (+ (u ,soff) (shl lane (u 2))))
             (decl float s0 (?: (< r0 V) (fadd-rn-op (fadd-rn-op ,c0 (ref sh_red lb)) (fadd-rn-op (ref sh_red (+ lb (u 128))) (ref sh_red (+ lb (u 256))))) (f -1.0e30)))
             (decl float s1 (?: (< r0 V) (fadd-rn-op (fadd-rn-op ,c1 (ref sh_red (+ lb (u 1)))) (fadd-rn-op (ref sh_red (+ lb (u 129))) (ref sh_red (+ lb (u 257))))) (f -1.0e30)))
             (decl float s2 (?: (< r1 V) (fadd-rn-op (fadd-rn-op ,c2 (ref sh_red (+ lb (u 2)))) (fadd-rn-op (ref sh_red (+ lb (u 130))) (ref sh_red (+ lb (u 258))))) (f -1.0e30)))
             (decl float s3 (?: (< r1 V) (fadd-rn-op (fadd-rn-op ,c3 (ref sh_red (+ lb (u 3)))) (fadd-rn-op (ref sh_red (+ lb (u 131))) (ref sh_red (+ lb (u 259))))) (f -1.0e30)))
             (decl float bm0 (?: (or (> s2 s0) (and (== s2 s0) (< r1 r0))) s2 s0))
             (decl uint  im0 (?: (or (> s2 s0) (and (== s2 s0) (< r1 r0))) r1 r0))
             (decl float bm1 (?: (or (> s3 s1) (and (== s3 s1) (< r1 r0))) s3 s1))
             (decl uint  im1 (?: (or (> s3 s1) (and (== s3 s1) (< r1 r0))) r1 r0))
             ,@(apply append
                 (map (lambda (d)
                        (tile-ir-stmts L
                          (scope
                            (decl float ov0 (warp-down bm0 (u ,d))) (decl uint oi0 (warp-down im0 (u ,d)))
                            (when (or (> ov0 bm0) (and (== ov0 bm0) (< oi0 im0))) (set! bm0 ov0) (set! im0 oi0))
                            (decl float ov1 (warp-down bm1 (u ,d))) (decl uint oi1 (warp-down im1 (u ,d)))
                            (when (or (> ov1 bm1) (and (== ov1 bm1) (< oi1 im1))) (set! bm1 ov1) (set! im1 oi1)))))
                      '(16 8 4)))
             (when (== gid4 (u 0))
               (when (or (> bm0 ,bv0) (and (== bm0 ,bv0) (< im0 ,bi0))) (set! ,bv0 bm0) (set! ,bi0 im0))
               (when (or (> bm1 ,bv1) (and (== bm1 ,bv1) (< im1 ,bi1))) (set! ,bv1 bm1) (set! ,bi1 im1))))))
    (if (fx= ms 0) (list (cons 'scope body)) (tile-ir-stmts L (when (> rows (u ,mb)) ,@body)))))

(def (emit-portable-lmhead-q6k-tc-unit L) => :list
  (list 'gpu-unit
    '(struct StLmQ6P  (uint V) (uint H) (uint n_blks) (uint M))
    '(struct StRtr24P (uint H) (uint n_exp) (uint top_k) (uint M))

    '(inline-fn uint kont_st_q6_sub32 ((uint q))
       (return (bit-or (bit-and q (u 522133279))
                       (* (bit-and (bit-not q) (u 538976288)) (u 7)))))

    '(inline-fn float kont_st_s8_byte ((uint w) (uint bi))
       (decl uint u (bit-and (shr w (shl bi (u 3))) (u 255)))
       (return (cast float (?: (>= u (u 128)) (- (cast int u) (int 256)) (cast int u)))))

    (list 'inline-fn 'uint 'kont_st_q6_u32
          (list (list (tile-ir L (gptr-ro uchar)) 'W) '(ulong bo))
          (car (tile-ir-stmts L
                 (when (== (bit-and bo (call ulong (u 2))) (call ulong (u 0)))
                   (return (ldg (cast-ro uint (+ W bo)))))))
          (car (tile-ir-stmts L
                 (decl (gptr-ro uint) wp (cast-ro uint (+ W (- bo (call ulong (u 2))))))))
          (car (tile-ir-stmts L
                 (return (bit-or (shr (ldg wp) (u 16)) (shl (ldg (+ wp (u 1))) (u 16)))))))

    ;; 1. Single-Pass `M=5..32` INT8 TC `Q6_K` LM-Head + Fused 256-Block Argmax
    ;;    `grid = (256, ceil(M/32))`, `block = (128, 1)` — ZERO logits DRAM traffic (`6 KiB` SMEM)!
    (tile-kernel-2d-tid L 'kont_stile_tc_int8_lmhead_q6k_argmax_f32
      ((ro uchar Wq 0) (ro int Q8 1) (rw float Bval 2) (rw uint Bidx 3) (const StLmQ6P p 4))
      (local-array float sh_red 1536)
      (decl uint p0 (* (gid-y) (u 32)))
      (when (>= p0 (field p M)) (return))
      (decl uint rows (min2 (u 32) (- (field p M) p0)))
      (decl uint V (field p V)) (decl uint nblk (shr (field p H) (u 8))) (decl uint nq8 (shr (field p H) (u 5)))
      (decl uint gid4 (shr lane (u 2))) (decl uint tid4 (bit-and lane (u 3)))
      (decl float bv00 (f -1.0e30)) (decl uint bi00 (u 0)) (decl float bv01 (f -1.0e30)) (decl uint bi01 (u 0))
      (decl float bv10 (f -1.0e30)) (decl uint bi10 (u 0)) (decl float bv11 (f -1.0e30)) (decl uint bi11 (u 0))
      (decl float bv20 (f -1.0e30)) (decl uint bi20 (u 0)) (decl float bv21 (f -1.0e30)) (decl uint bi21 (u 0))
      (decl float bv30 (f -1.0e30)) (decl uint bi30 (u 0)) (decl float bv31 (f -1.0e30)) (decl uint bi31 (u 0))
      (decl uint r_stride (shl (field p n_blks) (u 4)))
      (for (decl uint r_base (shl (gid-x) (u 4))) (< r_base V) (+= r_base r_stride)
        (decl uint r0 (+ r_base gid4)) (decl uint r1 (+ r0 (u 8)))
        ,@(%decl-12 L %lm-accs)
        (for (decl uint b0 sg) (< b0 nblk) (+= b0 (u 4))
          (decl ulong sb0 (* (+ (* (call ulong r0) (call ulong nblk)) (call ulong b0)) (call ulong (u 210))))
          (decl ulong sb1 (* (+ (* (call ulong r1) (call ulong nblk)) (call ulong b0)) (call ulong (u 210))))
          (decl float d0w (?: (< r0 V) (f16-bits->f32 (ldg (cast-ro ushort (+ Wq (+ sb0 (call ulong (u 208))))))) (f 0.0)))
          (decl float d1w (?: (< r1 V) (f16-bits->f32 (ldg (cast-ro ushort (+ Wq (+ sb1 (call ulong (u 208))))))) (f 0.0)))
          (for (decl uint h (u 0)) (< h (u 2)) (+= h (u 1))
            (decl ulong ql_o (+ (call ulong (shl h (u 6))) (call ulong (shl tid4 (u 2)))))
            (decl ulong qh_o (+ (call ulong (+ (u 128) (shl h (u 5)))) (call ulong (shl tid4 (u 2)))))
            (decl ulong sc_o (call ulong (+ (u 192) (shl h (u 3)))))
            (decl uint sc0_0 (?: (< r0 V) (call kont_st_q6_u32 Wq (+ sb0 sc_o)) (u 0)))
            (decl uint sc0_1 (?: (< r0 V) (call kont_st_q6_u32 Wq (+ sb0 (+ sc_o (call ulong (u 4))))) (u 0)))
            (decl uint sc1_0 (?: (< r1 V) (call kont_st_q6_u32 Wq (+ sb1 sc_o)) (u 0)))
            (decl uint sc1_1 (?: (< r1 V) (call kont_st_q6_u32 Wq (+ sb1 (+ sc_o (call ulong (u 4))))) (u 0)))
            (decl uint qh0_0 (?: (< r0 V) (call kont_st_q6_u32 Wq (+ sb0 qh_o)) (u 0)))
            (decl uint qh0_1 (?: (< r0 V) (call kont_st_q6_u32 Wq (+ sb0 (+ qh_o (call ulong (u 16))))) (u 0)))
            (decl uint qh1_0 (?: (< r1 V) (call kont_st_q6_u32 Wq (+ sb1 qh_o)) (u 0)))
            (decl uint qh1_1 (?: (< r1 V) (call kont_st_q6_u32 Wq (+ sb1 (+ qh_o (call ulong (u 16))))) (u 0)))
            (decl uint bh (+ (shl b0 (u 3)) (shl h (u 2))))
            ;; Quarter pair (0, 2): load ONLY `ql_0/ql_1` now -> cuts live regs in half!
            (scope
              (decl uint ql0_0 (?: (< r0 V) (call kont_st_q6_u32 Wq (+ sb0 ql_o)) (u 0)))
              (decl uint ql0_1 (?: (< r0 V) (call kont_st_q6_u32 Wq (+ sb0 (+ ql_o (call ulong (u 16))))) (u 0)))
              (decl uint ql1_0 (?: (< r1 V) (call kont_st_q6_u32 Wq (+ sb1 ql_o)) (u 0)))
              (decl uint ql1_1 (?: (< r1 V) (call kont_st_q6_u32 Wq (+ sb1 (+ ql_o (call ulong (u 16))))) (u 0)))
              ,@(%emit-q6k-quarter L
                  '(bit-or (bit-and ql0_0 (u 252645135)) (shl (bit-and qh0_0 (u 50529027)) (u 4)))
                  '(bit-or (bit-and ql1_0 (u 252645135)) (shl (bit-and qh1_0 (u 50529027)) (u 4)))
                  '(bit-or (bit-and ql0_1 (u 252645135)) (shl (bit-and qh0_1 (u 50529027)) (u 4)))
                  '(bit-or (bit-and ql1_1 (u 252645135)) (shl (bit-and qh1_1 (u 50529027)) (u 4))) 0 1 'bh)
              ,@(%emit-q6k-quarter L
                  '(bit-or (bit-and (shr ql0_0 (u 4)) (u 252645135)) (shl (bit-and (shr qh0_0 (u 4)) (u 50529027)) (u 4)))
                  '(bit-or (bit-and (shr ql1_0 (u 4)) (u 252645135)) (shl (bit-and (shr qh1_0 (u 4)) (u 50529027)) (u 4)))
                  '(bit-or (bit-and (shr ql0_1 (u 4)) (u 252645135)) (shl (bit-and (shr qh0_1 (u 4)) (u 50529027)) (u 4)))
                  '(bit-or (bit-and (shr ql1_1 (u 4)) (u 252645135)) (shl (bit-and (shr qh1_1 (u 4)) (u 50529027)) (u 4))) 4 5 '(+ bh (u 2))))
            ;; Quarter pair (1, 3): load `ql_2/ql_3` reusing the exact same registers!
            (scope
              (decl uint ql0_2 (?: (< r0 V) (call kont_st_q6_u32 Wq (+ sb0 (+ ql_o (call ulong (u 32))))) (u 0)))
              (decl uint ql0_3 (?: (< r0 V) (call kont_st_q6_u32 Wq (+ sb0 (+ ql_o (call ulong (u 48))))) (u 0)))
              (decl uint ql1_2 (?: (< r1 V) (call kont_st_q6_u32 Wq (+ sb1 (+ ql_o (call ulong (u 32))))) (u 0)))
              (decl uint ql1_3 (?: (< r1 V) (call kont_st_q6_u32 Wq (+ sb1 (+ ql_o (call ulong (u 48))))) (u 0)))
              ,@(%emit-q6k-quarter L
                  '(bit-or (bit-and ql0_2 (u 252645135)) (shl (bit-and (shr qh0_0 (u 2)) (u 50529027)) (u 4)))
                  '(bit-or (bit-and ql1_2 (u 252645135)) (shl (bit-and (shr qh1_0 (u 2)) (u 50529027)) (u 4)))
                  '(bit-or (bit-and ql0_3 (u 252645135)) (shl (bit-and (shr qh0_1 (u 2)) (u 50529027)) (u 4)))
                  '(bit-or (bit-and ql1_3 (u 252645135)) (shl (bit-and (shr qh1_1 (u 2)) (u 50529027)) (u 4))) 2 3 '(+ bh (u 1)))
              ,@(%emit-q6k-quarter L
                  '(bit-or (bit-and (shr ql0_2 (u 4)) (u 252645135)) (shl (bit-and (shr qh0_0 (u 6)) (u 50529027)) (u 4)))
                  '(bit-or (bit-and (shr ql1_2 (u 4)) (u 252645135)) (shl (bit-and (shr qh1_0 (u 6)) (u 50529027)) (u 4)))
                  '(bit-or (bit-and (shr ql0_3 (u 4)) (u 252645135)) (shl (bit-and (shr qh0_1 (u 6)) (u 50529027)) (u 4)))
                  '(bit-or (bit-and (shr ql1_3 (u 4)) (u 252645135)) (shl (bit-and (shr qh1_1 (u 6)) (u 50529027)) (u 4))) 6 7 '(+ bh (u 3))))))
        (when (!= sg (u 0))
          ,@(apply append
              (map (lambda (ms c0 c1 c2 c3)
                     (let* ((mb (fx* ms 8)) (soff (fx* ms 384))
                            (body (tile-ir-stmts L
                                    (decl uint sb_o (+ (+ (u ,soff) (* (- sg (u 1)) (u 128))) (shl lane (u 2))))
                                    (set! (ref sh_red sb_o) ,c0) (set! (ref sh_red (+ sb_o (u 1))) ,c1)
                                    (set! (ref sh_red (+ sb_o (u 2))) ,c2) (set! (ref sh_red (+ sb_o (u 3))) ,c3))))
                       (if (fx= ms 0) (list (cons 'scope body)) (tile-ir-stmts L (when (> rows (u ,mb)) ,@body)))))
                   '(0 1 2 3) '(a00 a10 a20 a30) '(a01 a11 a21 a31) '(a02 a12 a22 a32) '(a03 a13 a23 a33))))
        (barrier)
        (when (== sg (u 0))
          ,@(%emit-argmax-epilogue-slice L 0 'a00 'a01 'a02 'a03 'bv00 'bi00 'bv01 'bi01)
          ,@(%emit-argmax-epilogue-slice L 1 'a10 'a11 'a12 'a13 'bv10 'bi10 'bv11 'bi11)
          ,@(%emit-argmax-epilogue-slice L 2 'a20 'a21 'a22 'a23 'bv20 'bi20 'bv21 'bi21)
          ,@(%emit-argmax-epilogue-slice L 3 'a30 'a31 'a32 'a33 'bv30 'bi30 'bv31 'bi31))
        (barrier))
      (when (and (== sg (u 0)) (== gid4 (u 0)))
        (decl uint nb (field p n_blks))
        (decl uint gx (gid-x))
        ,@(apply append
            (map (lambda (ms bva bia bvb bib)
                   (let ((mb (fx* ms 8)))
                     (tile-ir-stmts L
                       (scope
                         (decl uint m0 (+ (u ,mb) (shl tid4 (u 1)))) (decl uint m1 (+ m0 (u 1)))
                         (when (< m0 rows)
                           (decl ulong bo0 (+ (* (call ulong (+ p0 m0)) (call ulong nb)) (call ulong gx)))
                           (set! (ref Bval bo0) ,bva) (set! (ref Bidx bo0) ,bia))
                         (when (< m1 rows)
                           (decl ulong bo1 (+ (* (call ulong (+ p0 m1)) (call ulong nb)) (call ulong gx)))
                           (set! (ref Bval bo1) ,bvb) (set! (ref Bidx bo1) ,bib))))))
                 '(0 1 2 3) '(bv00 bv10 bv20 bv30) '(bi00 bi10 bi20 bi30) '(bv01 bv11 bv21 bv31) '(bi01 bi11 bi21 bi31)))))

    ;; 2. Single-Pass `257`-CTA 4-Warp Register-Weight Fused Router + ShExp Gate (`M = 1..32`!)
    ;;    `grid=(n_exp + 1, 1)`, `block=(128, 1)` — loads each `Wrtr` weight ONCE into 4 `float4`
    ;;    registers (`512 float4 / 128 threads = 4`), streaming L2-resident `Hin[0..M-1]` in 4-row chunks!
    (tile-kernel-2d-tid L 'kont_stile_router_logits_m24_f32
      ((ro float Hin 0) (ro float Wrtr 1) (ro float Wsh 2)
       (rw float Rlog 3) (rw float ShGate 4) (const StRtr24P p 5))
      (local-array float sh_r 16)
      (decl uint r (gid-x)) (decl uint nexp (field p n_exp)) (decl uint M (field p M))
      (decl uint H (field p H)) (decl uint h4 (shr H (u 2)))
      (when (> r nexp) (return))
      (decl (gptr-ro float4) wp (cast-ro float4 (?: (< r nexp) (+ Wrtr (* (call ulong r) (call ulong H))) Wsh)))
      (decl (gptr-ro float4) hp (cast-ro float4 Hin))
      (decl float4 w0 (?: (< tid h4) (ldg (+ wp (call ulong tid))) (call make_float4 (f 0.0) (f 0.0) (f 0.0) (f 0.0))))
      (decl float4 w1 (?: (< (+ tid (u 128)) h4) (ldg (+ wp (call ulong (+ tid (u 128))))) (call make_float4 (f 0.0) (f 0.0) (f 0.0) (f 0.0))))
      (decl float4 w2 (?: (< (+ tid (u 256)) h4) (ldg (+ wp (call ulong (+ tid (u 256))))) (call make_float4 (f 0.0) (f 0.0) (f 0.0) (f 0.0))))
      (decl float4 w3 (?: (< (+ tid (u 384)) h4) (ldg (+ wp (call ulong (+ tid (u 384))))) (call make_float4 (f 0.0) (f 0.0) (f 0.0) (f 0.0))))
      (for (decl uint m0 (u 0)) (< m0 M) (+= m0 (u 4))
        (decl uint rm (min2 (u 4) (- M m0)))
        (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
        ,@(apply append
            (map (lambda (k asym)
                   (let ((body
                           (tile-ir-stmts L
                             (decl ulong hb (* (call ulong (+ m0 (u ,k))) (call ulong h4)))
                             (when (< tid h4)
                               (decl float4 x0 (ldg (+ hp (+ hb (call ulong tid)))))
                               (set! ,asym (fma (field w0 x) (field x0 x) (fma (field w0 y) (field x0 y) (fma (field w0 z) (field x0 z) (fma (field w0 w) (field x0 w) ,asym))))))
                             (when (< (+ tid (u 128)) h4)
                               (decl float4 x1 (ldg (+ hp (+ hb (call ulong (+ tid (u 128)))))))
                               (set! ,asym (fma (field w1 x) (field x1 x) (fma (field w1 y) (field x1 y) (fma (field w1 z) (field x1 z) (fma (field w1 w) (field x1 w) ,asym))))))
                             (when (< (+ tid (u 256)) h4)
                               (decl float4 x2 (ldg (+ hp (+ hb (call ulong (+ tid (u 256)))))))
                               (set! ,asym (fma (field w2 x) (field x2 x) (fma (field w2 y) (field x2 y) (fma (field w2 z) (field x2 z) (fma (field w2 w) (field x2 w) ,asym))))))
                             (when (< (+ tid (u 384)) h4)
                               (decl float4 x3 (ldg (+ hp (+ hb (call ulong (+ tid (u 384)))))))
                               (set! ,asym (fma (field w3 x) (field x3 x) (fma (field w3 y) (field x3 y) (fma (field w3 z) (field x3 z) (fma (field w3 w) (field x3 w) ,asym))))))
                             (for (decl uint i (+ tid (u 512))) (< i h4) (+= i (u 128))
                               (decl float4 ww (ldg (+ wp (call ulong i))))
                               (decl float4 xx (ldg (+ hp (+ hb (call ulong i)))))
                               (set! ,asym (fma (field ww x) (field xx x) (fma (field ww y) (field xx y) (fma (field ww z) (field xx z) (fma (field ww w) (field xx w) ,asym))))))
                             ,@(%emit-warp-sum L asym)
                             (when (== lane (u 0)) (set! (ref sh_r (+ (shl (u ,k) (u 2)) sg)) ,asym)))))
                     (if (fx= k 0) (list (cons 'scope body)) (tile-ir-stmts L (when (> rm (u ,k)) ,@body)))))
                 '(0 1 2 3) '(a0 a1 a2 a3)))
        (barrier)
        (when (and (== sg (u 0)) (< lane rm))
          (decl uint lb (shl lane (u 2)))
          (decl float tot (fadd-rn-op (fadd-rn-op (ref sh_r lb) (ref sh_r (+ lb (u 1))))
                                      (fadd-rn-op (ref sh_r (+ lb (u 2))) (ref sh_r (+ lb (u 3))))))
          (decl uint mm (+ m0 lane))
          (if (< r nexp)
            ((set! (ref Rlog (+ (* (call ulong mm) (call ulong nexp)) (call ulong r))) tot))
            ((set! (ref ShGate mm) (/ (f 1.0) (fadd-rn-op (f 1.0) (expf (neg tot))))))))
        (barrier)))))

;; 3. Portable `EMMU` FP16-Store / FP32-Acc `K`-Fold Speculative Multi-Session GDN
;;    Unlocks `B=6xK=4=24` and `B=8xK=3=24` on 24 GiB silicon with `0` extra VRAM!
(def (emit-portable-emmu-fp16-gdn-spec-unit L) => :list
  (list 'gpu-unit
    '(struct F16SpecGdnP (uint nk) (uint nv) (uint dk) (uint dv) (uint B) (uint K) (float eps) (uint _p0))
    (tile-kernel-2d-tid L 'kont_stile_gdn_state_multisess_spec_f16store_f32
      ((ro float Qkv 0) (ro float AlphaIn 1) (ro float BetaIn 2) (ro float SsmA 3)
       (ro float DtBias 4) (rw ushort StatePool 5) (ro uint GdnSlots 6) (rw float Yraw 7)
       (const F16SpecGdnP p 8))
      (local-array float qsh 128) (local-array float ksh 128)
      (decl uint nv (field p nv)) (decl uint gx (gid-x))
      (decl uint b (/ gx nv)) (decl uint hv (% gx nv))
      (when (>= b (field p B)) (return))
      (decl uint nk (field p nk)) (decl uint dk (field p dk)) (decl uint dv (field p dv)) (decl uint K (field p K))
      (decl uint hk (% hv nk)) (decl uint vc (+ (* (gid-y) (u 4)) sg))
      (decl uint conv_ch (+ (* (* (u 2) nk) dk) (* nv dv)))
      (decl ulong st_stride (* (* (call ulong nv) (call ulong dv)) (call ulong dk)))
      (decl ulong hd_off (+ (* (* (call ulong hv) (call ulong dv)) (call ulong dk)) (* (call ulong vc) (call ulong dk))))
      ;; Initial live state resides in `GdnSlots[b*K + K - 1]`!
      (decl uint live_sl (ref GdnSlots (+ (* b K) (- K (u 1)))))
      (decl ulong st_init (+ (* (call ulong live_sl) st_stride) hd_off))
      (decl uint l4 (shl lane (u 2)))
      (decl float s0 (f 0.0)) (decl float s1 (f 0.0)) (decl float s2 (f 0.0)) (decl float s3 (f 0.0))
      (when (and (< vc dv) (< (+ l4 (u 3)) dk))
        (decl uint2 v2 (ldg (cast-ro uint2 (+ StatePool (+ st_init (call ulong l4))))))
        (set! s0 (f16-bits->f32 (cast ushort (bit-and (field v2 x) (u 65535)))))
        (set! s1 (f16-bits->f32 (cast ushort (shr (field v2 x) (u 16)))))
        (set! s2 (f16-bits->f32 (cast ushort (bit-and (field v2 y) (u 65535)))))
        (set! s3 (f16-bits->f32 (cast ushort (shr (field v2 y) (u 16))))))
      (for (decl uint k (u 0)) (< k K) (+= k (u 1))
        (decl uint row (+ (* b K) k))
        (decl ulong qkv_b (* (call ulong row) (call ulong conv_ch)))
        (decl ulong q_base (+ qkv_b (* (call ulong hk) (call ulong dk))))
        (decl ulong k_base (+ q_base (* (call ulong nk) (call ulong dk))))
        (when (== sg (u 0))
          (decl float qss (f 0.0)) (decl float kss (f 0.0))
          (for (decl uint i lane) (< i dk) (+= i (u 32))
            (decl float qv (ref Qkv (+ q_base (call ulong i))))
            (decl float kv (ref Qkv (+ k_base (call ulong i))))
            (set! qss (fma qv qv qss)) (set! kss (fma kv kv kss)))
          ,@(%emit-warp-sum L 'qss) ,@(%emit-warp-sum L 'kss)
          (decl float inv_q (* (rsqrt (fadd-rn-op (warp-bcast-op qss (u 0)) (field p eps))) (rsqrt (cast float dk))))
          (decl float inv_k (rsqrt (fadd-rn-op (warp-bcast-op kss (u 0)) (field p eps))))
          (for (decl uint i lane) (< i dk) (+= i (u 32))
            (set! (ref qsh i) (* (ref Qkv (+ q_base (call ulong i))) inv_q))
            (set! (ref ksh i) (* (ref Qkv (+ k_base (call ulong i))) inv_k))))
        (barrier)
        (when (< vc dv)
          (decl ulong v_idx (+ qkv_b (+ (* (* (call ulong (u 2)) (call ulong nk)) (call ulong dk))
                                        (+ (* (call ulong hv) (call ulong dv)) (call ulong vc)))))
          (decl ulong ab_idx (+ (* (call ulong row) (call ulong nv)) (call ulong hv)))
          (decl float ab (fadd-rn-op (ref AlphaIn ab_idx) (ref DtBias hv)))
          (decl float sp (?: (> ab (f 20.0)) ab (call log1pf (expf ab))))
          (decl float decay (expf (* (ref SsmA hv) sp)))
          (decl float beta (/ (f 1.0) (fadd-rn-op (f 1.0) (expf (neg (ref BetaIn ab_idx))))))
          (decl float v_val (ref Qkv v_idx))
          (set! s0 (* decay s0)) (set! s1 (* decay s1)) (set! s2 (* decay s2)) (set! s3 (* decay s3))
          (decl float kh0 (?: (< l4 dk) (ref ksh l4) (f 0.0)))
          (decl float kh1 (?: (< (+ l4 (u 1)) dk) (ref ksh (+ l4 (u 1))) (f 0.0)))
          (decl float kh2 (?: (< (+ l4 (u 2)) dk) (ref ksh (+ l4 (u 2))) (f 0.0)))
          (decl float kh3 (?: (< (+ l4 (u 3)) dk) (ref ksh (+ l4 (u 3))) (f 0.0)))
          (decl float pred (fma s3 kh3 (fma s2 kh2 (fma s1 kh1 (* s0 kh0)))))
          ,@(%emit-warp-sum L 'pred)
          (decl float delta (* beta (- v_val (warp-bcast-op pred (u 0)))))
          (set! s0 (fma delta kh0 s0)) (set! s1 (fma delta kh1 s1))
          (set! s2 (fma delta kh2 s2)) (set! s3 (fma delta kh3 s3))
          ;; Write post-step-k FP16 state directly to `GdnSlots[b*K + k]` via 64-bit `uint2` store
          ;; and round-trip `s0..s3` after `y_acc` so step `k+1` is 0-ULP bit-identical to `K=1`!
          (decl float qh0 (?: (< l4 dk) (ref qsh l4) (f 0.0)))
          (decl float qh1 (?: (< (+ l4 (u 1)) dk) (ref qsh (+ l4 (u 1))) (f 0.0)))
          (decl float qh2 (?: (< (+ l4 (u 2)) dk) (ref qsh (+ l4 (u 2))) (f 0.0)))
          (decl float qh3 (?: (< (+ l4 (u 3)) dk) (ref qsh (+ l4 (u 3))) (f 0.0)))
          (decl float y_acc (fma s3 qh3 (fma s2 qh2 (fma s1 qh1 (* s0 qh0)))))
          ,@(%emit-warp-sum L 'y_acc)
          (when (== lane (u 0))
            (set! (ref Yraw (+ (* (* (call ulong row) (call ulong nv)) (call ulong dv))
                               (+ (* (call ulong hv) (call ulong dv)) (call ulong vc))))
                  y_acc))
          (decl uint dst_sl (ref GdnSlots row))
          (decl ulong st_dst (+ (* (call ulong dst_sl) st_stride) hd_off))
          (when (< (+ l4 (u 3)) dk)
            (decl ushort h0 (f32->f16-bits s0)) (decl ushort h1 (f32->f16-bits s1))
            (decl ushort h2 (f32->f16-bits s2)) (decl ushort h3 (f32->f16-bits s3))
            (decl uint p0 (bit-or (cast uint h0) (shl (cast uint h1) (u 16))))
            (decl uint p1 (bit-or (cast uint h2) (shl (cast uint h3) (u 16))))
            (set! (ref (lcast uint2 (+ StatePool (+ st_dst (call ulong l4)))) (u 0)) (call make_uint2 p0 p1))
            (set! s0 (f16-bits->f32 h0)) (set! s1 (f16-bits->f32 h1))
            (set! s2 (f16-bits->f32 h2)) (set! s3 (f16-bits->f32 h3))))
        (barrier)))))
