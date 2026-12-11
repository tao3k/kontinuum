;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable GPU-Native Pre-Swizzled `Q4_0_GPU` Cold-Arena Repack,
;;; Batch-Invariant `sA-half4` + `warp-xor` Vector-Tile (`B in {2..8}`, `0-ULP`),
;;; and Linear-Coalesced FP32 `0-ULP` MMA (`BM in {8, 16}`, `BN = 32`, `BK = 64`)
;;; (`kernel/tile-pipeline/graph-ast/gpu-native-quant-tiles.ss`, ADR-0246).
;;;
;;; Contiguous `1,152 B` (`9 x 128 B` cache-line-aligned, `0%` bloat) Tile Layout:
;;;   For each `(tn in 0..ceil(N/32)-1, kp in 0..K/64-1)` tile (`tidx = tn*nk64 + kp`):
;;;     `tbase = W_gpu + tidx * 1152ul` (single linear hardware-prefetched stream)
;;;     - `[0 .. 1024)`: `128` contiguous `uint2` (`8` cache lines) in exact
;;;       `ltid = 0..127` order (`r = ltid>>2`, `q = ltid&3`), pre-swizzled for
;;;       `0-ULP` magic-bias `0x64006400` unpack `(as_half2(...) - 1032.0h)`.
;;;     - `[1024 .. 1152)`: `64` contiguous `half` scales (`1` cache line)
;;;       indexed directly by `ltid >> 1` (`r*2 + (q>>1)`).
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering
        :tao3k/kontinuum/kernel/tile-pipeline/tile-op-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/tile-op-prototypes
        "./spec-quant-formats.ss")

(export
  +q4gpu-tile-n+
  +q4gpu-tile-k+
  +q4gpu-tile-q-bytes+
  +q4gpu-tile-s-bytes+
  +q4gpu-tile-total-bytes+
  Q4GpuTilePackOp.
  Q4GpuTileLinearOp.
  Q4GpuTileGluOp.
  Q4GpuVecLinearOp.
  Q4GpuVecGluOp.
  +q4-gpu-native-op-catalog+
  emit-gpu-native-quant-tiles-ast)

(def +q4gpu-tile-n+           32)
(def +q4gpu-tile-k+           64)
(def +q4gpu-tile-q-bytes+   1024)
(def +q4gpu-tile-s-bytes+    128)
(def +q4gpu-tile-total-bytes+ 1152)
(def +q4gpu-sk+               68) ;; 64 + 4 half padding (8B aligned, bank-conflict-free)

;; Unpack pre-swizzled `uint2 (vx, vy)` + `half2 hd` into `16` contiguous `half`s
;; at `dst[0..15]` (`0-ULP` exact `(n - 8) * d`, ZERO `shl`, ZERO `0.0625h`).
(def (%emit-unpack-q4gpu-u2 L vx-sym vy-sym hd-sym dst-expr)
  (let ((pair (lambda (v sh)
                (let ((shifted (if (= sh 0) v `(shr ,v (u ,sh)))))
                  `(* (- ,(.call L .u32-as-f16x2
                            `(bit-or (bit-and ,shifted (u 983055))
                                     (u 1677747200)))
                         h1032) ,hd-sym)))))
    (tile-ir-stmts L
      (st-local half4 ,dst-expr            (call half4 ,(pair vx-sym 0) ,(pair vx-sym 4)))
      (st-local half4 (+ ,dst-expr (u 4))  (call half4 ,(pair vx-sym 8) ,(pair vx-sym 12)))
      (st-local half4 (+ ,dst-expr (u 8))  (call half4 ,(pair vy-sym 0) ,(pair vy-sym 4)))
      (st-local half4 (+ ,dst-expr (u 12)) (call half4 ,(pair vy-sym 8) ,(pair vy-sym 12))))))

;; Unpack pre-swizzled `uint2 (vx, vy)` into exact integer `[-8..+7]` `4 x half4`
;; registers `<pfx>0..<pfx>3` (hoisted scale -> 1 FP32 FMA per batch slot).
(def (%emit-unpack-q4gpu-regs L vx-sym vy-sym pfx)
  (let ((pair (lambda (v sh)
                (let ((shifted (if (= sh 0) v `(shr ,v (u ,sh)))))
                  `(- ,(.call L .u32-as-f16x2
                         `(bit-or (bit-and ,shifted (u 983055))
                                  (u 1677747200)))
                      h1032)))))
    (tile-ir-stmts L
      (decl half4 ,(%sym pfx 0) (call half4 ,(pair vx-sym 0) ,(pair vx-sym 4)))
      (decl half4 ,(%sym pfx 1) (call half4 ,(pair vx-sym 8) ,(pair vx-sym 12)))
      (decl half4 ,(%sym pfx 2) (call half4 ,(pair vy-sym 0) ,(pair vy-sym 4)))
      (decl half4 ,(%sym pfx 3) (call half4 ,(pair vy-sym 8) ,(pair vy-sym 12))))))

;; Stage `M <= 8` rows of `X[:, k0..k0+63]` into `sA[M][68]` (`half4`, 1 pass, 128t).
(def (%emit-load-sa-f16-128t L M x-sym k-sym)
  (tile-ir-stmts L
    (if (< a_r (u ,M))
      ((if (and (< a_r B) (< (+ k0 a_c) ,k-sym))
         ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sk+)) a_c))
            (f32x4->f16x4 (ld-ro float4 (+ (+ ,x-sym (* (call ulong a_r) (call ulong ,k-sym))) (+ k0 a_c))))))
         ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sk+)) a_c)) (call half4 (f16-lit 0.0)))))))))

;; Native FP16 `half4` multiply-accumulate against broadcast `sA`, scaled in FP32.
(def (%emit-q4vec-dot-sa-m L M acc-pfx w-pfx d-sym)
  (tile-ir-stmts L
    (for-unroll (m (%iota M))
      (if-compile (= m 0)
        ((scope
           (decl (lptr-ro half) xp (+ sA q_off))
           (decl half4 x0 (ld-local half4 xp))
           (decl half4 x1 (ld-local half4 (+ xp (u 4))))
           (decl half4 x2 (ld-local half4 (+ xp (u 8))))
           (decl half4 x3 (ld-local half4 (+ xp (u 12))))
           (decl half4 s (+ (+ (* ,(%sym w-pfx 0) x0) (* ,(%sym w-pfx 1) x1))
                            (+ (* ,(%sym w-pfx 2) x2) (* ,(%sym w-pfx 3) x3))))
           (+= ,(%sym acc-pfx 0)
               (* ,d-sym (f16->f32 (+ (+ (field s x) (field s y)) (+ (field s z) (field s w))))))))
        ((if (< (u ,m) B)
           ((scope
              (decl (lptr-ro half) xp (+ sA (+ (u ,(fx* m +q4gpu-sk+)) q_off)))
              (decl half4 x0 (ld-local half4 xp))
              (decl half4 x1 (ld-local half4 (+ xp (u 4))))
              (decl half4 x2 (ld-local half4 (+ xp (u 8))))
              (decl half4 x3 (ld-local half4 (+ xp (u 12))))
              (decl half4 s (+ (+ (* ,(%sym w-pfx 0) x0) (* ,(%sym w-pfx 1) x1))
                               (+ (* ,(%sym w-pfx 2) x2) (* ,(%sym w-pfx 3) x3))))
              (+= ,(%sym acc-pfx m)
                  (* ,d-sym (f16->f32 (+ (+ (field s x) (field s y)) (+ (field s z) (field s w))))))))))))))

;; ---------------------------------------------------------------------------
;; 1. One-Shot Cold-Arena Contiguous `1,152 B` Tile Repacker (`mg_pack_q4_gpu_tile`)
;; ---------------------------------------------------------------------------

(.def (Q4GpuTilePackOp. self [TileOpBase.])
  op-family: 'q4-gpu-tile-pack
  feature-name: 'q4-gpu-native-layout
  impl-name: 'q4-gpu-tile-preswizzle-pack
  op-kind: 'pack dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_pack"
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_pack_q4_gpu_tile"
  .emit-ast:
    (lambda (L)
      (let ((pack8 (lambda (off-base)
                     (let ((b (lambda (j) `(?: (== hi (u 0))
                                               (bit-and (call uint (ref bp (u ,(+ 2 off-base j)))) (u 15))
                                               (shr (call uint (ref bp (u ,(+ 2 off-base j)))) (u 4))))))
                       `(bit-or
                          (bit-or (bit-or ,(b 0) (shl ,(b 1) (u 16)))
                                  (bit-or (shl ,(b 2) (u 4)) (shl ,(b 3) (u 20))))
                          (bit-or (bit-or (shl ,(b 4) (u 8)) (shl ,(b 5) (u 24)))
                                  (bit-or (shl ,(b 6) (u 12)) (shl ,(b 7) (u 28)))))))))
        (tile-kernel-2d-tid L 'mg_pack_q4_gpu_tile
          ((ro uchar W_raw 0) (rw uchar W_gpu 1) (const uint N 2) (const uint K 3))
          (decl uint tn (gid-x))
          (decl uint kp (gid-y))
          (decl uint nt32 (shr (+ N (u 31)) (int 5)))
          (decl uint nk64 (shr K (int 6)))
          (if (or (>= tn nt32) (>= kp nk64)) ((return)))
          (decl ulong tidx (+ (* (call ulong tn) (call ulong nk64)) (call ulong kp)))
          (decl uint r (shr tid (int 2)))
          (decl uint q (bit-and tid (u 3)))
          (decl uint row (+ (* tn (u 32)) r))
          (decl uint blk (+ (shl kp (u 1)) (shr q (u 1))))
          (decl uint hi  (bit-and q (u 1)))
          (decl (gptr-rw uchar) tbase (+ W_gpu (* tidx (ul 1152))))
          (decl (gptr-rw uint) wq (cast (gptr-rw uint) tbase))
          (decl (gptr-rw half) ws (cast (gptr-rw half) (+ tbase (ul 1024))))
          (decl uint q_out (shl tid (u 1)))
          (decl uint s_out (shr tid (u 1)))
          (if (>= row N)
            ((set! (ref wq q_out) (u 2290649224))
             (set! (ref wq (+ q_out (u 1))) (u 2290649224))
             (if (== hi (u 0)) ((set! (ref ws s_out) (f16-lit 0.0)))))
            ((decl ulong nblk (shl (call ulong nk64) (u 1)))
             (decl (gptr-ro uchar) bp (+ W_raw (* (+ (* (call ulong row) nblk) (call ulong blk)) (ul 18))))
             (decl half d (ld-f16-raw bp))
             (if (== hi (u 0)) ((set! (ref ws s_out) d)))
             (set! (ref wq q_out) ,(pack8 0))
             (set! (ref wq (+ q_out (u 1))) ,(pack8 8))))))))

;; ---------------------------------------------------------------------------
;; 2. Linear-Coalesced `Q4_0_GPU` FP32 `0-ULP` MMA (`BM in {8, 16}`, `BN=32`)
;; ---------------------------------------------------------------------------

(.def (Q4GpuTileLinearOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-narrow-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 16 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 9 max-batch: 16
  operand-a-reuse: 4
  pso-name: (string-append "mg_qmm_q4gpu_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float Y 2)
           (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
          (decl uint tn (gid-x))
          (decl uint n0 (* tn (u 32)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0)))
          (decl uint nk64 (shr K (int 6)))
          (local-array half sA (* BM +q4gpu-sk+))
          (local-array half sB (* 32 +q4gpu-sk+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint sg_n (* sg (u 8)))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl uint br  (shr tid (int 2)))
          (decl uint bq  (bit-and tid (u 3)))
          (decl (lptr-rw half) sb_dst (+ sB (+ (* br (u ,+q4gpu-sk+)) (shl bq (int 4)))))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl uint hs_idx (shr tid (u 1)))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
          (decl half2 hd_cur (call half2 (ref (cast-ro half (+ tptr (ul 1024))) hs_idx)))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (and (< a_r bm) (< (+ k0 a_c) K))
              ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sk+)) a_c))
                 (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
              ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sk+)) a_c)) (call half4 (f16-lit 0.0)))))
            (when-compile m16?
              (if (and (< (+ a_r (u 8)) bm) (< (+ k0 a_c) K))
                ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+q4gpu-sk+)) a_c))
                   (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 (+ a_r (u 8)))) (call ulong K))) (+ k0 a_c))))))
                ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+q4gpu-sk+)) a_c)) (call half4 (f16-lit 0.0))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (%emit-unpack-q4gpu-u2 L 'vx 'vy 'hd_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) tid))
               (set! hd_cur (call half2 (ref (cast-ro half (+ tnx (ul 1024))) hs_idx)))))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)
              (mma-load mb sB +q4gpu-sk+ kk sg_n #t)
              (mma-frag ma0)
              (mma-load ma0 sA +q4gpu-sk+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1)
                (mma-load ma1 sA +q4gpu-sk+ kk (u 8) #f)
                (mma-mulacc c1 ma1 mb)))
            (barrier))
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

(.def (Q4GpuTileGluOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-narrow-mma
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 16 bn: 32 bk: 64 bank-pad: 4 warps: 8 min-batch: 9 max-batch: 16
  operand-a-reuse: 2
  pso-name: (string-append "mg_glu_q4gpu_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
           (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
          (decl uint tn (gid-x))
          (decl uint n0 (* tn (u 32)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0)))
          (decl uint nk64 (shr K (int 6)))
          (local-array half sA  (* BM +q4gpu-sk+))
          (local-array half sBg (* 32 +q4gpu-sk+))
          (local-array half sBu (* 32 +q4gpu-sk+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint is_u_sg (shr sg (int 2)))
          (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
          (decl uint is_u_t  (shr tid (int 7)))
          (decl uint ltid    (bit-and tid (u 127)))
          (decl uint a_r     (shr tid (int 4)))
          (decl uint a_c     (shl (bit-and tid (u 15)) (int 2)))
          (decl uint br      (shr ltid (int 2)))
          (decl uint bq      (bit-and ltid (u 3)))
          (decl (lptr-rw half) sb_dst (+ (?: (!= is_u_t (u 0)) sBu sBg)
                                         (+ (* br (u ,+q4gpu-sk+)) (shl bq (int 4)))))
          (decl (gptr-ro uchar) w_cur (?: (!= is_u_t (u 0)) Wu_gpu Wg_gpu))
          (decl (gptr-ro uchar) tptr (+ w_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl uint hs_idx (shr ltid (u 1)))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
          (decl half2 hd_cur (call half2 (ref (cast-ro half (+ tptr (ul 1024))) hs_idx)))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if-compile m16?
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sk+)) a_c))
                    (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sk+)) a_c)) (call half4 (f16-lit 0.0))))))
              ((if (< tid (u 128))
                 ((if (and (< a_r bm) (< (+ k0 a_c) K))
                    ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sk+)) a_c))
                       (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                    ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sk+)) a_c)) (call half4 (f16-lit 0.0)))))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (%emit-unpack-q4gpu-u2 L 'vx 'vy 'hd_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
               (set! hd_cur (call half2 (ref (cast-ro half (+ tnx (ul 1024))) hs_idx)))))
            (if (== is_u_sg (u 0))
              ((pragma-unroll)
               (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                 (mma-frag mb) (mma-load mb sBg +q4gpu-sk+ kk sg_n #t)
                 (mma-frag ma0) (mma-load ma0 sA +q4gpu-sk+ kk (u 0) #f)
                 (mma-mulacc c0 ma0 mb)
                 (when-compile m16?
                   (mma-frag ma1) (mma-load ma1 sA +q4gpu-sk+ kk (u 8) #f)
                   (mma-mulacc c1 ma1 mb))))
              ((pragma-unroll)
               (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                 (mma-frag mb) (mma-load mb sBu +q4gpu-sk+ kk sg_n #t)
                 (mma-frag ma0) (mma-load ma0 sA +q4gpu-sk+ kk (u 0) #f)
                 (mma-mulacc c0 ma0 mb)
                 (when-compile m16?
                   (mma-frag ma1) (mma-load ma1 sA +q4gpu-sk+ kk (u 8) #f)
                   (mma-mulacc c1 ma1 mb)))))
            (barrier))
          (decl (lptr-rw float) sCg (lcast float sBg))
          (decl (lptr-rw float) sCu (lcast float sBu))
          (if (== is_u_sg (u 0))
            ((mma-store c0 sCg 32 sg_n (u 0)) (when-compile m16? (mma-store c1 sCg 32 sg_n (u 8))))
            ((mma-store c0 sCu 32 sg_n (u 0)) (when-compile m16? (mma-store c1 sCu 32 sg_n (u 8)))))
          (barrier)
          (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
            (decl uint r (shr i (int 5)))
            (decl uint c (bit-and i (u 31)))
            (if (< (+ n0 c) N)
              ((set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                     (* (call mg_act (ref sCg i) act_kind) (ref sCu i))))))))))

;; ---------------------------------------------------------------------------
;; 3. Batch-Invariant `sA-half4` + `warp-xor` Vector-Tile (`B in {2..8}`, `0-ULP`!)
;;    `32 rows / TG`, `4 lanes / row`, `128t`, `0.5..1.1 KiB` `sA` ONLY, ZERO `sB`,
;;    ZERO `sR`, ZERO epilogue barriers, single-stream `1,152 B` tile loads,
;;    native FP16 `half4` ALU, identical `(t0+t1)+(t2+t3)` reduction across `B`!
;; ---------------------------------------------------------------------------

(.def (Q4GpuVecLinearOp. self [ZeroShiftHoistedGemvOp.])
  op-family: 'q4-gpu-native-vec
  feature-name: 'q4-gpu-native-vec
  impl-name: 'q4-gpu-sa-half4-warp-xor-vector-tile
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 2 max-batch: 4
  sram-bytes: (fx* (fx* (.@ self bm) +q4gpu-sk+) 2)
  live-mmas: 0 requires-half-staging?: #t uses-matrix-engine?: #f
  pso-name: (string-append "mg_qmm_q4vec_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm))
             (ms (%iota BM))
             (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-1d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float Y 2)
           (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
          (decl uint tn (gid-1d))
          (decl uint n0 (* tn (u 32)))
          (if (>= n0 N) ((return)))
          (decl uint nk64 (shr K (int 6)))
          (local-array half sA (* BM +q4gpu-sk+))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl uint br  (shr tid (int 2)))
          (decl uint bq  (bit-and tid (u 3)))
          (decl uint q_off (shl bq (int 4)))
          (decl uint hs_idx (shr tid (u 1)))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (for-unroll (m ms) (decl float ,(%sym "a_" m) (f 0.0)))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (splice (%emit-load-sa-f16-128t L BM 'X 'K))
            (barrier)
            (decl (gptr-ro uchar) cur (+ tptr (* (call ulong kp) (ul 1152))))
            (decl uint2 v  (ref (cast-ro uint2 cur) tid))
            (decl float df (f16->f32 (ref (cast-ro half (+ cur (ul 1024))) hs_idx)))
            (decl uint vx (field v x)) (decl uint vy (field v y))
            (scope
              (splice (%emit-unpack-q4gpu-regs L 'vx 'vy "w_"))
              (splice (%emit-q4vec-dot-sa-m L BM "a_" "w_" 'df)))
            (barrier))
          (for-unroll (m ms)
            (if-compile (= m 0)
              ((decl float sv (+ ,(%sym "a_" 0) (warp-xor ,(%sym "a_" 0) (u 1))))
               (set! sv (+ sv (warp-xor sv (u 2))))
               (if (and (== bq (u 0)) (< (+ n0 br) N))
                 ((decl ulong yi (call ulong (+ n0 br)))
                  (set! (ref Y yi) (?: (!= add_y (u 0)) (+ (ref Y yi) sv) sv)))))
              ((if (< (u ,m) B)
                 ((decl float sv (+ ,(%sym "a_" m) (warp-xor ,(%sym "a_" m) (u 1))))
                  (set! sv (+ sv (warp-xor sv (u 2))))
                  (if (and (== bq (u 0)) (< (+ n0 br) N))
                    ((decl ulong yi (+ (* (ul ,m) (call ulong N)) (call ulong (+ n0 br))))
                     (set! (ref Y yi) (?: (!= add_y (u 0)) (+ (ref Y yi) sv) sv)))))))))))))

(.def (Q4GpuVecGluOp. self [ZeroShiftHoistedGemvOp.])
  op-family: 'q4-gpu-native-vec
  feature-name: 'q4-gpu-native-vec
  impl-name: 'q4-gpu-sa-half4-warp-xor-vector-glu
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 2 max-batch: 4
  sram-bytes: (fx* (fx* (.@ self bm) +q4gpu-sk+) 2)
  live-mmas: 0 requires-half-staging?: #t uses-matrix-engine?: #f
  pso-name: (string-append "mg_glu_q4vec_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm))
             (ms (%iota BM))
             (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-1d-tid L nm
          ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
           (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
          (decl uint tn (gid-1d))
          (decl uint n0 (* tn (u 32)))
          (if (>= n0 N) ((return)))
          (decl uint nk64 (shr K (int 6)))
          (local-array half sA (* BM +q4gpu-sk+))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl uint br  (shr tid (int 2)))
          (decl uint bq  (bit-and tid (u 3)))
          (decl uint q_off (shl bq (int 4)))
          (decl uint hs_idx (shr tid (u 1)))
          (decl ulong tbase_off (* (* (call ulong tn) (call ulong nk64)) (ul 1152)))
          (decl (gptr-ro uchar) tpg (+ Wg_gpu tbase_off))
          (decl (gptr-ro uchar) tpu (+ Wu_gpu tbase_off))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (for-unroll (m ms)
            (decl float ,(%sym "g_" m) (f 0.0))
            (decl float ,(%sym "u_" m) (f 0.0)))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (splice (%emit-load-sa-f16-128t L BM 'X 'K))
            (barrier)
            (decl ulong toff (* (call ulong kp) (ul 1152)))
            (scope
              (decl (gptr-ro uchar) cg (+ tpg toff))
              (decl uint2 v  (ref (cast-ro uint2 cg) tid))
              (decl float df (f16->f32 (ref (cast-ro half (+ cg (ul 1024))) hs_idx)))
              (decl uint vx (field v x)) (decl uint vy (field v y))
              (splice (%emit-unpack-q4gpu-regs L 'vx 'vy "wg_"))
              (splice (%emit-q4vec-dot-sa-m L BM "g_" "wg_" 'df)))
            (scope
              (decl (gptr-ro uchar) cu (+ tpu toff))
              (decl uint2 v  (ref (cast-ro uint2 cu) tid))
              (decl float df (f16->f32 (ref (cast-ro half (+ cu (ul 1024))) hs_idx)))
              (decl uint vx (field v x)) (decl uint vy (field v y))
              (splice (%emit-unpack-q4gpu-regs L 'vx 'vy "wu_"))
              (splice (%emit-q4vec-dot-sa-m L BM "u_" "wu_" 'df)))
            (barrier))
          (for-unroll (m ms)
            (if-compile (= m 0)
              ((decl float gv (+ ,(%sym "g_" 0) (warp-xor ,(%sym "g_" 0) (u 1))))
               (set! gv (+ gv (warp-xor gv (u 2))))
               (decl float uv (+ ,(%sym "u_" 0) (warp-xor ,(%sym "u_" 0) (u 1))))
               (set! uv (+ uv (warp-xor uv (u 2))))
               (if (and (== bq (u 0)) (< (+ n0 br) N))
                 ((set! (ref Y (call ulong (+ n0 br))) (* (call mg_act gv act_kind) uv)))))
              ((if (< (u ,m) B)
                 ((decl float gv (+ ,(%sym "g_" m) (warp-xor ,(%sym "g_" m) (u 1))))
                  (set! gv (+ gv (warp-xor gv (u 2))))
                  (decl float uv (+ ,(%sym "u_" m) (warp-xor ,(%sym "u_" m) (u 1))))
                  (set! uv (+ uv (warp-xor uv (u 2))))
                  (if (and (== bq (u 0)) (< (+ n0 br) N))
                    ((set! (ref Y (+ (* (ul ,m) (call ulong N)) (call ulong (+ n0 br))))
                           (* (call mg_act gv act_kind) uv)))))))))))))

(def +q4-gpu-native-op-catalog+
  (list
    Q4GpuTilePackOp.
    (.cc Q4GpuTileLinearOp. bm: 8  min-batch: 5 max-batch: 8)
    (.cc Q4GpuTileLinearOp. bm: 16 min-batch: 9 max-batch: 16)
    (.cc Q4GpuTileGluOp.    bm: 8  min-batch: 5 max-batch: 8)
    (.cc Q4GpuTileGluOp.    bm: 16 min-batch: 9 max-batch: 16)
    (.cc Q4GpuVecLinearOp.  bm: 4  min-batch: 2 max-batch: 4)
    (.cc Q4GpuVecLinearOp.  bm: 8  min-batch: 5 max-batch: 8)
    (.cc Q4GpuVecGluOp.     bm: 4  min-batch: 2 max-batch: 4)
    (.cc Q4GpuVecGluOp.     bm: 8  min-batch: 5 max-batch: 8)))

(def (emit-gpu-native-quant-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +q4-gpu-native-op-catalog+ lowering))
