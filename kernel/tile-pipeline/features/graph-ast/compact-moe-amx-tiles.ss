;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable 128-Thread (`4`-Warp) Compact-SRAM `BM=32` 3-Tier Adaptive
;;; MoE Matrix-Engine Tiles (`kernel/tile-pipeline/features/graph-ast/compact-moe-amx-tiles.ss`).
;;;
;;; Formal Feature Name:        `adaptive-compact-moe-mma`
;;; Formal Implementation Name: `three-tier-adaptive-moe-compact-sram-mma`
;;;
;;; Formally certified by `dev/proofs/lean/CompactMoeAndRecurrentChainSafety.lean`
;;; and `dev/proofs/quint/compact_moe_recurrent_spec.qnt`:
;;;   - `stride = 36` halfs (`72B`: 8B-aligned, zero 32-bank conflict!)
;;;   - `mg_moe_gu_camx_{q4_0,iq4xs}` (`6.75 KiB` -> `4 TGs/core`): 3-tier adaptive
;;;     `cnt` (`<=8`, `<=16`, `17..32`), `c0 += 32` full-64 coverage, 2x `BN=32`
;;;     stripes (100% ABI-compatible with `indir_gu_a`), dual-stream `Wg+Wu` load!
;;;   - `mg_moe_dn_camx_{q4_0,q4_k}` (`6.75 KiB` -> `4 TGs/core`): 3-tier adaptive
;;;     `cnt` (`<=8`, `<=16`, `17..32`), `c0 += 32`, `BN=64`, in-place `sB` store!
;;;   - Accumulator grids, `sg_m/sg_n`, `a_r/a_c`, `sA` staging and K-MAC loops are all
;;;     derived from the Lean-4-verified `kernel/s-tile-lang/geometry.ss` (`mma-warp-grid`,
;;;     `coop-copy-plan`, `tile-layout`): ZERO hand-written tile geometry!
;;;   - ZERO raw vendor GPU tokens: lowers across Metal, CUDA, ROCm, Ascend, Vulkan!

(import (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats)

(export
  emit-cmoe-w32-2t
  emit-cmoe-grid
  emit-cmoe-sa-coords
  emit-cmoe-stage-sa-contig
  emit-compact-moe-amx-tiles-ast)

(def +cmoe-stride+ 36)

(def (%cmoe-blk-shift qname)
  (cond ((or (string=? qname "q4_0") (string=? qname "q8_0")) 5) (else 8)))

;; 2-threads-per-row (`bh in {0, 1}`) dequant of `BK=32` elements into `dst[0..31]` (`half`).
;; Supports `q4_0`, `q8_0`, `q4_k`, `iq4xs` (strict `2B`/`4B`/`8B`-aligned loads!).
(def (emit-cmoe-w32-2t qname L w-sym row-expr n-sym nb-sym k0-sym bh-sym dst-expr)
  (let ((z-body
          `((decl uint zoff (* ,bh-sym (u 16)))
            ,(.call L .st-local 'half4 `(+ ,dst-expr zoff) `(call half4 ,(.call L .f16-lit 0.0)))
            ,(.call L .st-local 'half4 `(+ (+ ,dst-expr zoff) (u 4)) `(call half4 ,(.call L .f16-lit 0.0)))
            ,(.call L .st-local 'half4 `(+ (+ ,dst-expr zoff) (u 8)) `(call half4 ,(.call L .f16-lit 0.0)))
            ,(.call L .st-local 'half4 `(+ (+ ,dst-expr zoff) (u 12)) `(call half4 ,(.call L .f16-lit 0.0)))))
        (ld-body
          (cond
            ((string=? qname "q4_0")
             (let ((q4-2 (lambda (u)
                           `(* (- ,(.call L .u32-as-f16x2
                                     `(bit-or (bit-or (bit-and ,u (u 15))
                                                      (shl (bit-and ,u (u 3840)) (u 8)))
                                              (u 1677747200)))
                                  h1032) hd))))
               `((decl ,(.call L .gptr-ro 'uchar) bp
                       (+ ,w-sym (* (+ (* (call ulong ,row-expr) (call ulong ,nb-sym))
                                       (call ulong (shr ,k0-sym (int 5))))
                                    (ul 18))))
                 (decl half2 hd    (call half2 ,(.call L .ld-f16-raw 'bp)))
                 (decl half2 h1032 (call half2 ,(.call L .f16-lit 1032.0)))
                 (decl uint off (* ,bh-sym (u 8)))
                 (decl uint2 qv ,(.call L .ld-packed-u16x4 '(+ (+ bp (u 2)) off)))
                 (decl uint qa  (field qv x))
                 (decl uint qb  (field qv y))
                 (decl uint qah (shr qa (u 4)))
                 (decl uint qbh (shr qb (u 4)))
                 ,(.call L .st-local 'half4 `(+ ,dst-expr off)          `(call half4 ,(q4-2 'qa)  ,(q4-2 '(shr qa (u 16)))))
                 ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u 4))  `(call half4 ,(q4-2 'qb)  ,(q4-2 '(shr qb (u 16)))))
                 ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u 16)) `(call half4 ,(q4-2 'qah) ,(q4-2 '(shr qah (u 16)))))
                 ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u 20)) `(call half4 ,(q4-2 'qbh) ,(q4-2 '(shr qbh (u 16))))))))
            ((string=? qname "q8_0")
             (if (.@ L has-packed-char4?)
               `((decl ,(.call L .gptr-ro 'uchar) bp
                       (+ ,w-sym (* (+ (* (call ulong ,row-expr) (call ulong ,nb-sym))
                                       (call ulong (shr ,k0-sym (int 5))))
                                    (ul 34))))
                 (decl half hd ,(.call L .ld-f16-raw 'bp))
                 (decl uint off (* ,bh-sym (u 16)))
                 (decl ,(.call L .gptr-ro 'uchar) qp (+ (+ bp (u 2)) off))
                 ,(.call L .st-local 'half4 `(+ ,dst-expr off)          `(* ,(.call L .ld-packed-s8x4-f16 'qp) hd))
                 ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u 4))  `(* ,(.call L .ld-packed-s8x4-f16 '(+ qp (u 4))) hd))
                 ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u 8))  `(* ,(.call L .ld-packed-s8x4-f16 '(+ qp (u 8))) hd))
                 ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u 12)) `(* ,(.call L .ld-packed-s8x4-f16 '(+ qp (u 12))) hd)))
               (let ((pair2 (lambda (u)
                              `(* (- ,(.call L .u32-as-f16x2
                                        `(bit-or (bit-or (bit-and ,u (u 255))
                                                         (shl (bit-and ,u (u 65280)) (u 8)))
                                                 (u 1677747200)))
                                     h1152) hd))))
                 `((decl ,(.call L .gptr-ro 'uchar) bp
                         (+ ,w-sym (* (+ (* (call ulong ,row-expr) (call ulong ,nb-sym))
                                         (call ulong (shr ,k0-sym (int 5))))
                                      (ul 34))))
                   (decl half2 hd    (call half2 ,(.call L .ld-f16-raw 'bp)))
                   (decl half2 h1152 (call half2 ,(.call L .f16-lit 1152.0)))
                   (decl uint off (* ,bh-sym (u 16)))
                   (decl ,(.call L .gptr-ro 'uchar) qp (+ (+ bp (u 2)) off))
                   ,@(apply append
                       (map (lambda (c)
                              `((scope
                                  (decl uint u0 (bit-xor (call uint ,(.call L .ld-ro 'ushort `(+ qp (u ,c)))) (u 32896)))
                                  (decl uint u1 (bit-xor (call uint ,(.call L .ld-ro 'ushort `(+ qp (u ,(+ c 2))))) (u 32896)))
                                  ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u ,c))
                                          `(call half4 ,(pair2 'u0) ,(pair2 'u1))))))
                            '(0 4 8 12)))))))
            ((string=? qname "iq4xs")
             `((decl uint sb (shr ,k0-sym (int 8)))
               (decl uint ib (bit-and (shr ,k0-sym (int 5)) (u 7)))
               (decl ,(.call L .gptr-ro 'uchar) bp
                     (+ ,w-sym (* (+ (* (call ulong ,row-expr) (call ulong ,nb-sym)) (call ulong sb)) (ul 136))))
               (decl uint2 hd ,(.call L .ld-ro 'uint2 'bp))
               (decl float d ,(.call L .u16-as-f16 '(call ushort (field hd x))))
               (decl uint sh (shr (field hd x) (u 16)))
               (decl uint sl32 (field hd y))
               (decl uint s_lo (bit-and (shr sl32 (* ib (u 4))) (u 15)))
               (decl uint s_hi (shl (bit-and (shr sh (* ib (u 2))) (u 3)) (u 4)))
               (decl half dl (call half (* d (call float (- (call int (bit-or s_lo s_hi)) (int 32))))))
               (decl uint off (* ,bh-sym (u 8)))
               (decl ,(.call L .gptr-ro 'uchar) qp (+ (+ (+ bp (u 8)) (* ib (u 16))) off))
               (decl uint q0 ,(.call L .ld-ro 'uint 'qp))
               (decl uint q1 ,(.call L .ld-ro 'uint '(+ qp (u 4))))
               ,(.call L .st-local 'half4 `(+ ,dst-expr off)
                       `(* (call half4
                             (call half (ref kMgIq4Nl (bit-and q0 (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q0 (u 8)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q0 (u 16)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q0 (u 24)) (u 15))))) dl))
               ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u 4))
                       `(* (call half4
                             (call half (ref kMgIq4Nl (bit-and q1 (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q1 (u 8)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q1 (u 16)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q1 (u 24)) (u 15))))) dl))
               ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u 16))
                       `(* (call half4
                             (call half (ref kMgIq4Nl (bit-and (shr q0 (u 4)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q0 (u 12)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q0 (u 20)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q0 (u 28)) (u 15))))) dl))
               ,(.call L .st-local 'half4 `(+ (+ ,dst-expr off) (u 20))
                       `(* (call half4
                             (call half (ref kMgIq4Nl (bit-and (shr q1 (u 4)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q1 (u 12)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q1 (u 20)) (u 15))))
                             (call half (ref kMgIq4Nl (bit-and (shr q1 (u 28)) (u 15))))) dl))))
            (else ;; q4_k (144B / 256: strict 16B-aligned uint4 header + uint4 payload + magic-bias 0x64006400)
             `((decl uint sb    (shr ,k0-sym (int 8)))
               (decl uint sub   (bit-and (shr ,k0-sym (int 5)) (u 7)))
               (decl uint pair  (shr sub (int 1)))
               (decl uint is_hi (bit-and sub (u 1)))
               (decl ,(.call L .gptr-ro 'uchar) bp
                     (+ ,w-sym (* (+ (* (call ulong ,row-expr) (call ulong ,nb-sym)) (call ulong sb)) (ul 144))))
               (decl uint4 hd ,(.call L .ld-ro 'uint4 'bp))
               (decl float d  ,(.call L .u16-as-f16 '(call ushort (bit-and (field hd x) (u 65535)))))
               (decl float dm ,(.call L .u16-as-f16 '(call ushort (shr (field hd x) (u 16)))))
               (decl uint w0  (field hd y))
               (decl uint w1  (field hd z))
               (decl uint w2  (field hd w))
               (decl uint sh_p (+ (* (bit-and pair (u 1)) (u 16)) (* is_hi (u 8))))
               (decl uint sc
                     (?: (< pair (u 2))
                         (bit-and (shr w0 sh_p) (u 63))
                         (bit-or (bit-and (shr w2 sh_p) (u 15))
                                 (shl (bit-and (shr w0 (+ sh_p (u 6))) (u 3)) (u 4)))))
               (decl uint mn
                     (?: (< pair (u 2))
                         (bit-and (shr w1 sh_p) (u 63))
                         (bit-or (bit-and (shr w2 (+ sh_p (u 4))) (u 15))
                                 (shl (bit-and (shr w1 (+ sh_p (u 6))) (u 3)) (u 4)))))
               (decl half2 hds   (call half2 (call half (* d (call float sc)))))
               (decl half2 hdms  (call half2 (call half (neg (* dm (call float mn))))))
               (decl half2 h1024 (call half2 ,(.call L .f16-lit 1024.0)))
               (decl uint qoff (* ,bh-sym (u 16)))
               (decl uint lsh (* is_hi (u 4)))
               (decl uint4 qv ,(.call L .ld-ro 'uint4 '(+ (+ (+ bp (u 16)) (* pair (u 32))) qoff)))
               ,@(apply append
                   (map (lambda (cf)
                          (let ((c (car cf)) (fld (cdr cf)))
                            `((scope
                                (decl uint qs (shr (field qv ,fld) lsh))
                                (decl half2 v0 (+ (* (- ,(.call L .u32-as-f16x2
                                                           `(bit-or (bit-or (bit-and qs (u 15))
                                                                            (shl (bit-and qs (u 3840)) (u 8)))
                                                                    (u 1677747200)))
                                                        h1024) hds) hdms))
                                (decl half2 v1 (+ (* (- ,(.call L .u32-as-f16x2
                                                           `(bit-or (bit-or (bit-and (shr qs (u 16)) (u 15))
                                                                            (bit-and (shr qs (u 8)) (u 983040)))
                                                                    (u 1677747200)))
                                                        h1024) hds) hdms))
                                ,(.call L .st-local 'half4 `(+ (+ ,dst-expr qoff) (u ,c))
                                        '(call half4 v0 v1))))))
                        '((0 . x) (4 . y) (8 . z) (12 . w)))))))))
    `((if (< ,row-expr ,n-sym) ,ld-body ,z-body))))

;; ---------------------------------------------------------------------------
;; Unified Tile Geometry Algebra bindings (`kernel/s-tile-lang/geometry.ss`, Lean-4-verified)
;; ---------------------------------------------------------------------------

(def (%cmoe-sa-layout (bm : :fixnum))
  (make-affine-tile-layout bm 32 4 2))

(def (%cmoe-sa-copy (bm : :fixnum))
  (make-coop-copy-plan 128 bm 32 (cond ((fx= bm 8) 2) ((fx= bm 16) 4) (else 8))))

;; 4-warp FP32 compact grid: `BM <= 16` -> `1 x 4` warps; `BM = 32` -> `2 x 2` warps.
(def (emit-cmoe-grid (bm : :fixnum) (bn : :fixnum) (streams : :fixnum := 1)
                     acc-prefixes: (acc-pfx #f))
  (make-mma-warp-grid bm bn 32 4 'fp32-zero-ulp streams
                      warps-m-override: (if (fx>= bm 32) 2 1)
                      acc-prefixes: acc-pfx))

;; Contiguous `sA[BM][36]` staging for `BM in {8, 16, 32}` (`a_r`, `a_c` from `coop-copy-plan`).
(def (emit-cmoe-stage-sa-contig L (bm : :fixnum) src-sym k-sym k0-sym b0-sym bm-sym)
  (emit-coop-stage-contig! L (%cmoe-sa-copy bm) (%cmoe-sa-layout bm)
                           'sA src-sym k-sym k0-sym b0-sym bm-sym 'a_r 'a_c))

(def (emit-cmoe-sa-coords L (bm : :fixnum))
  (emit-coop-coords L (%cmoe-sa-copy bm) 'a_r 'a_c))

(def (%cmoe-stage-sa-indir L (bm : :fixnum) src-sym k-sym k0-sym cnt-sym row-id-sym)
  (emit-coop-stage-indir! L (%cmoe-sa-copy bm) (%cmoe-sa-layout bm)
                          'sA src-sym k-sym k0-sym cnt-sym (list row-id-sym) 'a_r 'a_c))

(def (%cmoe-dual-w-load qname L n-expr)
  (tile-ir-stmts L
    (if (< tid (u 64))
      ((splice (emit-cmoe-w32-2t qname L 'Wg `(+ ,n-expr b_r) 'ff_e 'nb 'k0 'b_h `(+ sBg (* b_r (u ,+cmoe-stride+))))))
      ((splice (emit-cmoe-w32-2t qname L 'Wu `(+ ,n-expr b_r) 'ff_e 'nb 'k0 'b_h `(+ sBu (* b_r (u ,+cmoe-stride+)))))))))

;; ---------------------------------------------------------------------------
;; (A) 3-Tier Adaptive `128t` Compact-SRAM `BM=32` MoE GU (`Q4_0` & `IQ4_XS`)
;;     Hoists `sA` indirect gather ONCE per `k0` across BOTH `BN=32` output stripes
;;     (`ga/ua` for `n0_base+0..31`, `gb/ub` for `n0_base+32..63`), keeping `6.75 KiB` SRAM!
;; ---------------------------------------------------------------------------
(def (%emit-moe-gu-epilogue L grid two-pass? n-expr)
  (let ((wr-row
          (lambda (idx-expr)
            (tile-ir-stmts L
              (decl uint p (+ (* (ref (ptr-field Bkt pair_tok) ,idx-expr) K)
                              (ref (ptr-field Bkt pair_slot) ,idx-expr)))
              (set! (ref moe_act (+ (* (call ulong p) (call ulong ff_e)) (call ulong (+ ,n-expr c))))
                    (* (call mg_act (ref sCg i) act_kind) (ref sCu i)))))))
    (if (not two-pass?)
      (tile-ir-stmts L
        (splice (emit-mma-grid-dual-store-sram! L grid 'sCg 'sCu 32 row-base: '(u 0) row-guard: #f))
        (barrier)
        (for (decl uint i tid) (< i (* cnt (u 32))) (+= i (u 128))
          (decl uint r (shr i (int 5)))
          (decl uint c (bit-and i (u 31)))
          (if (< (+ ,n-expr c) ff_e)
            ((splice (wr-row '(+ s0 r))))))
        (barrier))
      (tile-ir-stmts L
        (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
          (if (== (shr sg (int 1)) pass)
            ((splice (emit-mma-grid-dual-store-sram! L grid 'sCg 'sCu 32 row-base: '(u 0) row-guard: #f))))
          (barrier)
          (decl uint r_base (* pass (u 16)))
          (if (< r_base cnt)
            ((decl uint nr (call min (u 16) (- cnt r_base)))
             (for (decl uint i tid) (< i (* nr (u 32))) (+= i (u 128))
               (decl uint r (shr i (int 5)))
               (decl uint c (bit-and i (u 31)))
               (if (< (+ ,n-expr c) ff_e)
                 ((decl uint idx_s (+ (+ s0 r_base) r))
                  (splice (wr-row 'idx_s)))))))
          (barrier))))))

(def (%emit-moe-gu-tier qname L BM)
  (let ((two-pass? (= BM 32)))
    (if (not two-pass?)
      ;; BM=8/16: two hoisted stripe grids (`ga/ua`, `gb/ub`) fit strictly <= 8 live MMA tiles,
      ;; halving indirect X gathers with ZERO register spill!
      (let ((ga (emit-cmoe-grid BM 32 2 acc-prefixes: '("ga" "ua")))
            (gb (emit-cmoe-grid BM 32 2 acc-prefixes: '("gb" "ub"))))
        (tile-ir-stmts L
          (splice (emit-mma-grid-decls L ga))
          (splice (emit-mma-grid-decls L gb coords?: #f))
          (splice (emit-cmoe-sa-coords L BM))
          (decl uint tok_ar (?: (< a_r cnt) (ref (ptr-field Bkt pair_tok) (+ s0 a_r)) (u 0)))
          (decl uint n1 (+ n0_base (u 32)))
          (decl bool has_st1 (< n1 ff_e))
          (for (decl uint k0 (u 0)) (< k0 H) (+= k0 (u 32))
            (splice (%cmoe-stage-sa-indir L BM 'X 'H 'k0 'cnt 'tok_ar))
            (splice (%cmoe-dual-w-load qname L 'n0_base))
            (barrier)
            (splice (emit-mma-grid-k-mac! L ga 'sA 'sBg 'sBu +cmoe-stride+ row-guard: #f unroll?: #f))
            (barrier)
            (if has_st1
              ((splice (%cmoe-dual-w-load qname L 'n1))
               (barrier)
               (splice (emit-mma-grid-k-mac! L gb 'sA 'sBg 'sBu +cmoe-stride+ row-guard: #f unroll?: #f))
               (barrier))))
          (decl (lptr-rw float) sCg (lcast float sBg))
          (decl (lptr-rw float) sCu (lcast float sBu))
          (splice (%emit-moe-gu-epilogue L ga #f 'n0_base))
          (if has_st1
            ((splice (%emit-moe-gu-epilogue L gb #f 'n1))))))
      ;; BM=32: sequential BN=32 stripes keep live FP32 accumulators strictly <= 8 (ZERO register spill!)
      (let ((ga (emit-cmoe-grid 32 32 2 acc-prefixes: '("ga" "ua"))))
        (tile-ir-stmts L
          (splice (emit-mma-grid-decls L ga accs?: #f))
          (splice (emit-cmoe-sa-coords L 32))
          (decl uint tok_ar (?: (< a_r cnt) (ref (ptr-field Bkt pair_tok) (+ s0 a_r)) (u 0)))
          (for (decl uint st (u 0)) (< st (u 2)) (++ st)
            (decl uint n0 (+ n0_base (* st (u 32))))
            (if (< n0 ff_e)
              ((splice (emit-mma-grid-decls L ga coords?: #f))
               (for (decl uint k0 (u 0)) (< k0 H) (+= k0 (u 32))
                 (splice (%cmoe-stage-sa-indir L 32 'X 'H 'k0 'cnt 'tok_ar))
                 (splice (%cmoe-dual-w-load qname L 'n0))
                 (barrier)
                 (splice (emit-mma-grid-k-mac! L ga 'sA 'sBg 'sBu +cmoe-stride+ row-guard: #f unroll?: #f))
                 (barrier))
               (decl (lptr-rw float) sCg (lcast float sBg))
               (decl (lptr-rw float) sCu (lcast float sBu))
               (splice (%emit-moe-gu-epilogue L ga #t 'n0))))))))))

(def (%emit-moe-gu-camx qname L split?)
  (let ((nm  (%sym "mg_moe_gu_camx_" qname))
        (bsh (%cmoe-blk-shift qname))
        (bb  (if (string=? qname "q4_0") 18 136))
        (args (if split?
                (tile-args L
                  ((ro uchar Wg_all 0) (ro uchar Wu_all 1) (ro float X 2) (ro MgMoeBuckets Bkt 3)
                   (rw float moe_act 4) (const uint H 5) (const uint ff_e 6) (const uint K 7) (const uint act_kind 8)))
                (tile-args L
                  ((ro uchar W_gu 0) (ro float X 1) (ro MgMoeBuckets Bkt 2) (rw float moe_act 3)
                   (const uint H 4) (const uint ff_e 5) (const uint K 6) (const uint act_kind 7))))))
    (tile-kernel-2d-tid L nm
      ((splice-args args))
      (decl uint n0_base (* (gid-x) (u 64)))
      (if (or (>= n0_base ff_e) (>= (gid-y) (ptr-field Bkt n_amx))) ((return)))
      (decl uint u (ref (ptr-field Bkt idx_amx) (gid-y)))
      (decl uint e (ref (ptr-field Bkt unique_exp) u))
      (decl uint s0_base (ref (ptr-field Bkt exp_off) u))
      (decl uint total_cnt (- (ref (ptr-field Bkt exp_off) (+ u (u 1))) s0_base))
      (decl uint nb (shr H (int ,bsh)))
      (decl ulong rb (* (call ulong nb) (ul ,bb)))
      (if-compile split?
        ((decl ulong es (* (call ulong ff_e) rb))
         (decl (gptr-ro uchar) Wg (+ Wg_all (* (call ulong e) es)))
         (decl (gptr-ro uchar) Wu (+ Wu_all (* (call ulong e) es))))
        ((decl ulong es (* (call ulong (* (u 2) ff_e)) rb))
         (decl (gptr-ro uchar) Wg (+ W_gu (* (call ulong e) es)))
         (decl (gptr-ro uchar) Wu (+ Wg (* (call ulong ff_e) rb)))))
      (local-array half sA  (* 32 +cmoe-stride+))
      (local-array half sBg (* 32 +cmoe-stride+))
      (local-array half sBu (* 32 +cmoe-stride+))
      (decl uint b_r (shr (bit-and tid (u 63)) (int 1)))
      (decl uint b_h (bit-and tid (u 1)))
      (for (decl uint c0 (u 0)) (< c0 total_cnt) (+= c0 (u 32))
        (decl uint s0 (+ s0_base c0))
        (decl uint cnt (call min (u 32) (- total_cnt c0)))
        (if (<= cnt (u 8))
          ((splice (%emit-moe-gu-tier qname L 8)))
          ((if (<= cnt (u 16))
             ((splice (%emit-moe-gu-tier qname L 16)))
             ((splice (%emit-moe-gu-tier qname L 32))))))))))

;; ---------------------------------------------------------------------------
;; (B) 3-Tier Adaptive `128t` Compact-SRAM `BM=32, BN=64` MoE DOWN (`Q4_0`, `Q4_K`)
;; ---------------------------------------------------------------------------
(def (%emit-moe-dn-tier qname L BM)
  (let* ((two-pass? (= BM 32))
         (grid      (emit-cmoe-grid BM 64 1))
         (wr-row
           (lambda (idx-expr)
             (tile-ir-stmts L
               (decl uint pw (+ (* (ref (ptr-field Bkt pair_tok) ,idx-expr) K)
                                (ref (ptr-field Bkt pair_slot) ,idx-expr)))
               (set! (ref moe_tmp (+ (* (call ulong pw) (call ulong H)) (call ulong (+ n0 c)))) (ref sC i))))))
    (tile-ir-stmts L
      (splice (emit-mma-grid-decls L grid))
      (splice (emit-cmoe-sa-coords L BM))
      (decl uint p_ar (?: (< a_r cnt)
                          (+ (* (ref (ptr-field Bkt pair_tok) (+ s0 a_r)) K)
                             (ref (ptr-field Bkt pair_slot) (+ s0 a_r)))
                          (u 0)))
      (for (decl uint k0 (u 0)) (< k0 ff_e) (+= k0 (u 32))
        (splice (%cmoe-stage-sa-indir L BM 'moe_act 'ff_e 'k0 'cnt 'p_ar))
        (splice (emit-cmoe-w32-2t qname L 'Wd '(+ n0 b_r) 'H 'nb 'k0 'b_h `(+ sB (* b_r (u ,+cmoe-stride+)))))
        (barrier)
        (splice (emit-mma-grid-k-mac! L grid 'sA 'sB #f +cmoe-stride+ row-guard: #f unroll?: #f))
        (barrier))
      (decl (lptr-rw float) sC (lcast float sB))
      (if-compile (not two-pass?)
        ((splice (emit-mma-grid-store-sram! L grid 'sC 64 row-base: '(u 0) row-guard: #f))
         (barrier)
         (for (decl uint i tid) (< i (* cnt (u 64))) (+= i (u 128))
           (decl uint r (shr i (int 6)))
           (decl uint c (bit-and i (u 63)))
           (if (< (+ n0 c) H)
             ((splice (wr-row '(+ s0 r))))))
         (barrier))
        ((for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
           (if (== (shr sg (int 1)) pass)
             ((splice (emit-mma-grid-store-sram! L grid 'sC 64 row-base: '(u 0) row-guard: #f))))
           (barrier)
           (decl uint r_base (* pass (u 16)))
           (if (< r_base cnt)
             ((decl uint nr (call min (u 16) (- cnt r_base)))
              (for (decl uint i tid) (< i (* nr (u 64))) (+= i (u 128))
                (decl uint r (shr i (int 6)))
                (decl uint c (bit-and i (u 63)))
                (if (< (+ n0 c) H)
                  ((decl uint idx_s (+ (+ s0 r_base) r))
                   (splice (wr-row 'idx_s)))))))
           (barrier)))))))

(def (%emit-moe-dn-camx qname L)
  (let ((nm  (%sym "mg_moe_dn_camx_" qname))
        (bsh (%cmoe-blk-shift qname))
        (bb  (if (string=? qname "q4_0") 18 144)))
    (tile-kernel-2d-tid L nm
      ((ro uchar Wd_all 0) (ro float moe_act 1) (ro MgMoeBuckets Bkt 2) (rw float moe_tmp 3)
       (const uint H 4) (const uint ff_e 5) (const uint K 6))
      (decl uint n0 (* (gid-x) (u 64)))
      (if (or (>= n0 H) (>= (gid-y) (ptr-field Bkt n_amx))) ((return)))
      (decl uint u (ref (ptr-field Bkt idx_amx) (gid-y)))
      (decl uint e (ref (ptr-field Bkt unique_exp) u))
      (decl uint s0_base (ref (ptr-field Bkt exp_off) u))
      (decl uint total_cnt (- (ref (ptr-field Bkt exp_off) (+ u (u 1))) s0_base))
      (decl uint nb (shr ff_e (int ,bsh)))
      (decl ulong rb (* (call ulong nb) (ul ,bb)))
      (decl (gptr-ro uchar) Wd (+ Wd_all (* (* (call ulong e) (call ulong H)) rb)))
      (local-array half sA (* 32 +cmoe-stride+))
      (local-array half sB (* 64 +cmoe-stride+))
      (decl uint b_r (shr tid (int 1)))
      (decl uint b_h (bit-and tid (u 1)))
      (for (decl uint c0 (u 0)) (< c0 total_cnt) (+= c0 (u 32))
        (decl uint s0 (+ s0_base c0))
        (decl uint cnt (call min (u 32) (- total_cnt c0)))
        (if (<= cnt (u 8))
          ((splice (%emit-moe-dn-tier qname L 8)))
          ((if (<= cnt (u 16))
             ((splice (%emit-moe-dn-tier qname L 16)))
             ((splice (%emit-moe-dn-tier qname L 32))))))))))

(def (emit-compact-moe-amx-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-moe-gu-camx "q4_0"  lowering #f)
    (%emit-moe-gu-camx "iq4xs" lowering #t)
    (%emit-moe-dn-camx "q4_0"  lowering)
    (%emit-moe-dn-camx "q4_k"  lowering)))
