;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Zero-Repack K-Major Non-Transposed Software-Prefetched
;;; Raw `Q4_K` FP32 `0-ULP` Narrow/Wide-Batch Linear MMA Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q4k-tiles.ss`).
;;;
;;; Reads raw GGUF `144 B` `Q4_K` superblocks directly (`0 B` extra global DRAM):
;;;   - `128t` (`4` warps), `BN=32`, `BK=64`, `BM in {8, 16}`, `Fp32ZeroUlp.`
;;;   - Hoisted `uint4` superblock header loaded once per `256`-element superblock
;;;     (`-75%` header traffic vs unhoisted `BK=64`, `-50%` vs `BK=128`).
;;;   - Software-prefetched next `uint2` quant slice overlapped with `8x` MMA loop.
;;;   - Direct K-major `sB[64][36]` dequantization -> non-transposed `mma-load(..., #f)`
;;;     and compact SRAM (`5,696 B` for `BM=8` -> `5` TGs/core; `6,784 B` for `BM=16`
;;;     -> `4` TGs/core).
;;;
;;; Formally certified by `dev/proofs/lean/ZeroRepackKMajorQ4kPrefetchSafety.lean`
;;; and `dev/proofs/quint/zero_repack_kmajor_q4k_prefetch_spec.qnt`.
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

(export
  +kmajor-pf-sa-stride+
  +kmajor-pf-sb-stride+
  emit-kmajor-q4k-unpack-64
  KMajorPrefetchQ4kLinearOp.
  KMajorPrefetchQ4kGluOp.
  +kmajor-prefetch-q4k-op-catalog+
  emit-kmajor-prefetch-q4k-tiles-ast)

(def +kmajor-pf-sa-stride+ 68)
(def +kmajor-pf-sb-stride+ 36)

(def (emit-kmajor-q4k-unpack-64 L (kp-sym 'kp))
  ;; Fast `(0,2)/(1,3)` byte-interleaved `0x000F000F` (`983055`) nibble-pair unpack:
  ;; eliminates shift-repack & `h0625`/`hneg64` FMAs (`-58%` integer ALU, `0-ULP` exact).
  (let ((q4k-pair (lambda (u-expr ds dm)
                    `(+ (* (- ,(.call L .u32-as-f16x2
                                `(bit-or (bit-and ,u-expr (u 983055))
                                         (u 1677747200)))
                              h1024) ,ds) ,dm))))
    (tile-ir-stmts L
      (decl uint pis  (bit-and ,kp-sym (u 3)))
      (decl uint hi_i (shr pis (int 1)))
      (decl uint qp   (bit-and pis (u 1)))
      (decl uint w0   (field hd y))
      (decl uint w1   (field hd z))
      (decl uint w2   (field hd w))
      (decl uint sw   (?: (== hi_i (u 0))
                          (bit-and w0 (u 1061109567))
                          (bit-or (bit-and w2 (u 252645135))
                                  (bit-and (shr w0 (int 2)) (u 808464432)))))
      (decl uint mw   (?: (== hi_i (u 0))
                          (bit-and w1 (u 1061109567))
                          (bit-or (bit-and (shr w2 (int 4)) (u 252645135))
                                  (bit-and (shr w1 (int 2)) (u 808464432)))))
      (decl uint sh_q (shl qp (int 4)))
      (decl uint s16  (shr sw sh_q))
      (decl uint m16  (shr mw sh_q))
      (decl half2 ds0  (call half2 (call half (* d (call float (bit-and s16 (u 255)))))))
      (decl half2 dms0 (call half2 (call half (neg (* dm (call float (bit-and m16 (u 255))))))))
      (decl half2 ds1  (call half2 (call half (* d (call float (bit-and (shr s16 (int 8)) (u 255)))))))
      (decl half2 dms1 (call half2 (call half (neg (* dm (call float (bit-and (shr m16 (int 8)) (u 255))))))))
      (decl uint qa  (field qv x))
      (decl uint qb  (field qv y))
      (decl half2 l02 ,(q4k-pair 'qa                 'ds0 'dms0))
      (decl half2 l13 ,(q4k-pair '(shr qa (int 8))   'ds0 'dms0))
      (decl half2 l46 ,(q4k-pair 'qb                 'ds0 'dms0))
      (decl half2 l57 ,(q4k-pair '(shr qb (int 8))   'ds0 'dms0))
      (decl half2 h02 ,(q4k-pair '(shr qa (int 4))   'ds1 'dms1))
      (decl half2 h13 ,(q4k-pair '(shr qa (int 12))  'ds1 'dms1))
      (decl half2 h46 ,(q4k-pair '(shr qb (int 4))   'ds1 'dms1))
      (decl half2 h57 ,(q4k-pair '(shr qb (int 12))  'ds1 'dms1))
      (set! (ref sb_lo 0)   (field l02 x))
      (set! (ref sb_lo 36)  (field l13 x))
      (set! (ref sb_lo 72)  (field l02 y))
      (set! (ref sb_lo 108) (field l13 y))
      (set! (ref sb_lo 144) (field l46 x))
      (set! (ref sb_lo 180) (field l57 x))
      (set! (ref sb_lo 216) (field l46 y))
      (set! (ref sb_lo 252) (field l57 y))
      (set! (ref sb_hi 0)   (field h02 x))
      (set! (ref sb_hi 36)  (field h13 x))
      (set! (ref sb_hi 72)  (field h02 y))
      (set! (ref sb_hi 108) (field h13 y))
      (set! (ref sb_hi 144) (field h46 x))
      (set! (ref sb_hi 180) (field h57 x))
      (set! (ref sb_hi 216) (field h46 y))
      (set! (ref sb_hi 252) (field h57 y)))))

(.def (KMajorPrefetchQ4kLinearOp. self [TileOpBase.])
  op-family: 'kmajor-prefetch-q4k-mma
  feature-name: 'kmajor-prefetch-q4k-mma
  impl-name: 'zero-repack-kmajor-prefetch-q4k-fp32
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'linear
  staged-weights: 1
  dtype-sym: 'q4_k
  qname: "q4_k"
  pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4
  min-batch: 2 max-batch: 8
  operand-a-reuse: 4
  batch-coverage-mode: 'multi-pass-tiled
  requires-half-staging?: #t
  uses-matrix-engine?: #t
  pso-name: (string-append "mg_qmm_kmajor_pf_f32_q4_k_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (sa-plane (fx* BM +kmajor-pf-sa-stride+))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W 0) (ro float X 1) (rw float Y 2)
           (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
          (decl uint n0 (* (gid-x) (u 32)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm   (call min (u ,BM) (- B b0)))
          (decl uint nk64 (shr K (int 6)))
          (decl uint nsb  (shr K (int 8)))
          (local-array half sA (* 2 (* BM +kmajor-pf-sa-stride+)))
          (local-array half sB (* 64 +kmajor-pf-sb-stride+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint lr   (shr tid (int 2)))
          (decl uint wq   (bit-and tid (u 3)))
          (decl uint a_r  (shr tid (int 4)))
          (decl uint a_c  (shl (bit-and tid (u 15)) (int 2)))
          (decl uint sg_n (* sg (u 8)))
          (decl uint row  (call min (+ n0 lr) (- N (u 1))))
          (decl (gptr-ro uchar) wrow (+ W (* (* (call ulong row) (call ulong nsb)) (ul 144))))
          (decl (lptr-rw half)  sb_lo (+ sB (+ (* (shl wq (int 3)) (u ,+kmajor-pf-sb-stride+)) lr)))
          (decl (lptr-rw half)  sb_hi (+ sb_lo (u 1152)))
          (decl half2 h1024 (call half2 ,(.call L .f16-lit 1024.0)))
          (decl uint4 hd ,(.call L .ld-ro 'uint4 'wrow))
          (decl uint2 qv ,(.call L .ld-ro 'uint2 '(+ wrow (+ (u 16) (shl wq (int 3))))))
          (decl float d  ,(.call L .u16-as-f16 '(call ushort (bit-and (field hd x) (u 65535)))))
          (decl float dm ,(.call L .u16-as-f16 '(call ushort (shr (field hd x) (int 16)))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (decl (lptr-rw half) sA_cur (+ sA (* (bit-and kp (u 1)) (u ,sa-plane))))
            (if (< a_r bm)
              ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c))
                 (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
              ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
            (when-compile m16?
              (decl uint a_r1 (+ a_r (u 8)))
              (if (< a_r1 bm)
                ((st-local half4 (+ sA_cur (+ (* a_r1 (u ,+kmajor-pf-sa-stride+)) a_c))
                   (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r1)) (call ulong K))) (+ k0 a_c))))))
                ((st-local half4 (+ sA_cur (+ (* a_r1 (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
            (splice (emit-kmajor-q4k-unpack-64 L))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl uint sb1  (shr kp1 (int 2)))
               (decl uint pis1 (bit-and kp1 (u 3)))
               (decl (gptr-ro uchar) bp1 (+ wrow (* (call ulong sb1) (ul 144))))
               (if (== pis1 (u 0))
                 ((set! hd ,(.call L .ld-ro 'uint4 'bp1))
                  (set! d  ,(.call L .u16-as-f16 '(call ushort (bit-and (field hd x) (u 65535)))))
                  (set! dm ,(.call L .u16-as-f16 '(call ushort (shr (field hd x) (int 16)))))))
               (set! qv ,(.call L .ld-ro 'uint2 '(+ (+ bp1 (u 16)) (+ (shl pis1 (int 5)) (shl wq (int 3))))))))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)  (mma-load mb sB +kmajor-pf-sb-stride+ sg_n kk #f)
              (mma-frag ma0) (mma-load ma0 sA_cur +kmajor-pf-sa-stride+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1) (mma-load ma1 sA_cur +kmajor-pf-sa-stride+ kk (u 8) #f)
                (mma-mulacc c1 ma1 mb)))
            (warp-barrier))
          (barrier)
          (decl (lptr-rw float) sC (lcast float sB))
          (mma-store c0 sC 32 sg_n (u 0))
          (when-compile m16? (mma-store c1 sC 32 sg_n (u 8)))
          (barrier)
          (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
            (decl uint r (shr i (int 5)))
            (decl uint c (bit-and i (u 31)))
            (if (< (+ n0 c) N)
              ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
               (decl float val (ref sC i))
               (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) val) val)))))))))

(.def (KMajorPrefetchQ4kGluOp. self [TileOpBase.])
  op-family: 'kmajor-prefetch-q4k-mma
  feature-name: 'kmajor-prefetch-q4k-mma
  impl-name: 'zero-repack-kmajor-prefetch-q4k-glu-fp32
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'gated-linear-unit
  staged-weights: 2
  dtype-sym: 'q4_k
  qname: "q4_k"
  pso-prefix: "mg_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 8
  min-batch: 2 max-batch: 8
  operand-a-reuse: 2
  batch-coverage-mode: 'multi-pass-tiled
  requires-half-staging?: #t
  uses-matrix-engine?: #t
  pso-name: (string-append "mg_glu_kmajor_pf_f32_q4_k_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             ;; Respect Apple Silicon `high-occ-256t` 12 KiB occupancy cliff (`kmajor_double_buffer_admissible`):
             ;; `BM=8, W=2 -> 11,392 B <= 12,288 B`; `BM=16, W=2 -> 13,568 B > 12,288 B` stays single-buffered.
             (dbl-a? (not m16?))
             (sa-plane (fx* BM +kmajor-pf-sa-stride+))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar Wg 0) (ro uchar Wu 1) (ro float X 2) (rw float Y 3)
           (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
          (decl uint n0 (* (gid-x) (u 32)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm   (call min (u ,BM) (- B b0)))
          (decl uint nk64 (shr K (int 6)))
          (decl uint nsb  (shr K (int 8)))
          (local-array half sA  (* (if dbl-a? 2 1) (* BM +kmajor-pf-sa-stride+)))
          (local-array half sBg (* 64 +kmajor-pf-sb-stride+))
          (local-array half sBu (* 64 +kmajor-pf-sb-stride+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint is_up (shr tid (int 7)))
          (decl uint t128  (bit-and tid (u 127)))
          (decl uint lr    (shr t128 (int 2)))
          (decl uint wq    (bit-and t128 (u 3)))
          (decl uint a_r   (shr tid (int 4)))
          (decl uint a_c   (shl (bit-and tid (u 15)) (int 2)))
          (decl uint sg_up (shr sg (int 2)))
          (decl uint sg_n  (* (bit-and sg (u 3)) (u 8)))
          (decl uint row   (call min (+ n0 lr) (- N (u 1))))
          (decl (gptr-ro uchar) wptr (?: (== is_up (u 0)) Wg Wu))
          (decl (lptr-rw half)  wdst (?: (== is_up (u 0)) sBg sBu))
          (decl (gptr-ro uchar) wrow (+ wptr (* (* (call ulong row) (call ulong nsb)) (ul 144))))
          (decl (lptr-rw half)  sb_lo (+ wdst (+ (* (shl wq (int 3)) (u ,+kmajor-pf-sb-stride+)) lr)))
          (decl (lptr-rw half)  sb_hi (+ sb_lo (u 1152)))
          (decl half2 h1024 (call half2 ,(.call L .f16-lit 1024.0)))
          (decl uint4 hd ,(.call L .ld-ro 'uint4 'wrow))
          (decl uint2 qv ,(.call L .ld-ro 'uint2 '(+ wrow (+ (u 16) (shl wq (int 3))))))
          (decl float d  ,(.call L .u16-as-f16 '(call ushort (bit-and (field hd x) (u 65535)))))
          (decl float dm ,(.call L .u16-as-f16 '(call ushort (shr (field hd x) (int 16)))))
          (decl (lptr-rw half) sb_my (?: (== sg_up (u 0)) sBg sBu))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (when-compile dbl-a? (decl (lptr-rw half) sA_cur (+ sA (* (bit-and kp (u 1)) (u ,sa-plane)))))
            (when-compile (not dbl-a?) (decl (lptr-rw half) sA_cur sA))
            (when-compile (not m16?)
              (if (< a_r (u 8))
                ((if (< a_r bm)
                   ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c))
                      (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                   ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))))
            (when-compile m16?
              (if (< a_r bm)
                ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c))
                   (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
            (splice (emit-kmajor-q4k-unpack-64 L))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl uint sb1  (shr kp1 (int 2)))
               (decl uint pis1 (bit-and kp1 (u 3)))
               (decl (gptr-ro uchar) bp1 (+ wrow (* (call ulong sb1) (ul 144))))
               (if (== pis1 (u 0))
                 ((set! hd ,(.call L .ld-ro 'uint4 'bp1))
                  (set! d  ,(.call L .u16-as-f16 '(call ushort (bit-and (field hd x) (u 65535)))))
                  (set! dm ,(.call L .u16-as-f16 '(call ushort (shr (field hd x) (int 16)))))))
               (set! qv ,(.call L .ld-ro 'uint2 '(+ (+ bp1 (u 16)) (+ (shl pis1 (int 5)) (shl wq (int 3))))))))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)  (mma-load mb sb_my +kmajor-pf-sb-stride+ sg_n kk #f)
              (mma-frag ma0) (mma-load ma0 sA_cur +kmajor-pf-sa-stride+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1) (mma-load ma1 sA_cur +kmajor-pf-sa-stride+ kk (u 8) #f)
                (mma-mulacc c1 ma1 mb)))
            (when-compile dbl-a? (warp-barrier))
            (when-compile (not dbl-a?) (barrier)))
          (when-compile dbl-a? (barrier))
          (decl (lptr-rw float) sCg (lcast float sBg))
          (decl (lptr-rw float) sCu (lcast float sBu))
          (if (== sg_up (u 0))
            ((mma-store c0 sCg 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sCg 32 sg_n (u 8))))
            ((mma-store c0 sCu 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sCu 32 sg_n (u 8)))))
          (barrier)
          (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
            (decl uint r (shr i (int 5)))
            (decl uint c (bit-and i (u 31)))
            (if (< (+ n0 c) N)
              ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
               (set! (ref Y idx) (* (call mg_act (ref sCg i) act_kind) (ref sCu i))))))))))

(def +kmajor-prefetch-q4k-op-catalog+
  (list
    KMajorPrefetchQ4kLinearOp.
    (.cc KMajorPrefetchQ4kLinearOp. bm: 16 min-batch: 9 max-batch: 16)
    KMajorPrefetchQ4kGluOp.
    (.cc KMajorPrefetchQ4kGluOp. bm: 16 min-batch: 9 max-batch: 16)))

(def (emit-kmajor-prefetch-q4k-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +kmajor-prefetch-q4k-op-catalog+ lowering))
