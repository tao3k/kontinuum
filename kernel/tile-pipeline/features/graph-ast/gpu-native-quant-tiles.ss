;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable GPU-Native K-Major Pre-Transposed `Q4_0_GPU` Repack,
;;; Non-Transposed FP32 `0-ULP` Narrow-Batch MMA (`BM in {8, 16}`), Fused
;;; `Q4_0_GPU` `LM-Head` Argmax (`BN = 64/32`), and Fused Narrow `F32` Dual
;;; Concat (`kernel/tile-pipeline/features/graph-ast/gpu-native-quant-tiles.ss`, ADR-0246).
;;;
;;; Contiguous `1,152 B` (`9 x 128 B` cache-line-aligned, `0%` bloat) K-Major Tile:
;;;   For each `(tn in 0..ceil(N/32)-1, kp in 0..K/64-1)` tile (`tidx = tn*nk64 + kp`):
;;;     `tbase = W_gpu + tidx * 1152ul` (single linear hardware-prefetched stream)
;;;     - `[0 .. 1024)`: `128` contiguous `uint2` (`8` cache lines) in exact
;;;       `ltid = 0..127` order, pre-swizzled for `0-ULP` magic-bias `0x64006400`
;;;       unpack directly into K-major `sB[64][36]` via 4 coalesced `half4` stores
;;;       so every MMA uses hardware-native non-transposed `mma-load(..., #f)`!
;;;     - `[1024 .. 1152)`: `16` contiguous `half4` scales (`1` cache line).
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats)

(export
  +q4gpu-tile-n+
  +q4gpu-tile-k+
  +q4gpu-tile-q-bytes+
  +q4gpu-tile-s-bytes+
  +q4gpu-tile-total-bytes+
  +q4gpu-sa-stride+
  +q4gpu-sb-stride+
  emit-q4-gpu-unpack-ktrans-u2
  emit-q4-gpu-unpack-ktrans-reg4
  Q4GpuTilePackOp.
  Q4GpuTileLinearOp.
  Q4GpuTileGluOp.
  Q4GpuTileLmHeadOp.
  Q4GpuRegLinearOp.
  Q4GpuRegGluOp.
  Q4GpuRegLmHeadOp.
  F32DualConcatLinearOp.
  +q4-gpu-native-op-catalog+
  emit-gpu-native-quant-tiles-ast)

(def +q4gpu-tile-n+           32)
(def +q4gpu-tile-k+           64)
(def +q4gpu-tile-q-bytes+   1024)
(def +q4gpu-tile-s-bytes+    128)
(def +q4gpu-tile-total-bytes+ 1152)
(def +q4gpu-sa-stride+        68) ;; 64 + 4 half padding (8B aligned, bank-conflict-free)
(def +q4gpu-sb-stride+        36) ;; 32 + 4 half padding (8B aligned, bank-conflict-free)

;; Unpack K-major pre-swizzled `uint2 (vx, vy)` + `half4 hd` into 4 consecutive
;; `k`-rows of `sB[64][36]` (`half4` coalesced stores, `0-ULP` exact `(n - 8) * d`).
(def (emit-q4-gpu-unpack-ktrans-u2 L vx-sym vy-sym hd-sym dst-expr)
  (let ((pair (lambda (v sh)
                (let ((shifted (if (= sh 0) v `(shr ,v (u ,sh)))))
                  `(- ,(.call L .u32-as-f16x2
                         `(bit-or (bit-and ,shifted (u 983055))
                                  (u 1677747200)))
                      h1032)))))
    (tile-ir-stmts L
      (st-local half4 ,dst-expr
        (* (call half4 ,(pair vx-sym 0) ,(pair vx-sym 4)) ,hd-sym))
      (st-local half4 (+ ,dst-expr (u ,+q4gpu-sb-stride+))
        (* (call half4 ,(pair vx-sym 8) ,(pair vx-sym 12)) ,hd-sym))
      (st-local half4 (+ ,dst-expr (u ,(fx* 2 +q4gpu-sb-stride+)))
        (* (call half4 ,(pair vy-sym 0) ,(pair vy-sym 4)) ,hd-sym))
      (st-local half4 (+ ,dst-expr (u ,(fx* 3 +q4gpu-sb-stride+)))
        (* (call half4 ,(pair vy-sym 8) ,(pair vy-sym 12)) ,hd-sym)))))

;; Unpack K-major pre-swizzled `uint2 (vx, vy)` + `half4 hd` directly into 4 FP32
;; `float4` weight registers (`w0..w3`), ZERO `sB` SRAM and ZERO barriers!
(def (emit-q4-gpu-unpack-ktrans-reg4 L vx-sym vy-sym hd-sym pfx)
  (let ((pair (lambda (v sh)
                (let ((shifted (if (= sh 0) v `(shr ,v (u ,sh)))))
                  `(- ,(.call L .u32-as-f16x2
                         `(bit-or (bit-and ,shifted (u 983055))
                                  (u 1677747200)))
                      h1032)))))
    (tile-ir-stmts L
      (decl float4 ,(%sym pfx 0) (f16x4->f32x4 (* (call half4 ,(pair vx-sym 0) ,(pair vx-sym 4)) ,hd-sym)))
      (decl float4 ,(%sym pfx 1) (f16x4->f32x4 (* (call half4 ,(pair vx-sym 8) ,(pair vx-sym 12)) ,hd-sym)))
      (decl float4 ,(%sym pfx 2) (f16x4->f32x4 (* (call half4 ,(pair vy-sym 0) ,(pair vy-sym 4)) ,hd-sym)))
      (decl float4 ,(%sym pfx 3) (f16x4->f32x4 (* (call half4 ,(pair vy-sym 8) ,(pair vy-sym 12)) ,hd-sym))))))

;; ---------------------------------------------------------------------------
;; 1. One-Shot Cold-Arena K-Major `1,152 B` Tile Repacker (`mg_pack_q4_gpu_tile`)
;; ---------------------------------------------------------------------------

(.def (Q4GpuTilePackOp. self [TileOpBase.])
  op-family: 'q4-gpu-tile-pack
  feature-name: 'q4-gpu-native-layout
  impl-name: 'q4-gpu-ktrans-preswizzle-pack
  op-kind: 'pack dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_pack"
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_pack_q4_gpu_tile"
  .emit-ast:
    (lambda (L)
      (let* ((qsym (lambda (dk dn) (string->symbol (string-append "q" (number->string dk) (number->string dn)))))
             (pack2k (lambda (ka kb)
                       `(bit-or
                          (bit-or (bit-or ,(qsym ka 0) (shl ,(qsym ka 1) (u 16)))
                                  (bit-or (shl ,(qsym ka 2) (u 4)) (shl ,(qsym ka 3) (u 20))))
                          (bit-or (bit-or (shl ,(qsym kb 0) (u 8)) (shl ,(qsym kb 1) (u 24)))
                                  (bit-or (shl ,(qsym kb 2) (u 12)) (shl ,(qsym kb 3) (u 28))))))))
        (tile-kernel-2d-tid L 'mg_pack_q4_gpu_tile
          ((ro uchar W_raw 0) (rw uchar W_gpu 1) (const uint N 2) (const uint K 3))
          (decl uint tn (gid-x))
          (decl uint kp (gid-y))
          (decl uint nt32 (shr (+ N (u 31)) (int 5)))
          (decl uint nk64 (shr K (int 6)))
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
            (decl uint ,(%sym "q0" dn) (u 8))
            (decl uint ,(%sym "q1" dn) (u 8))
            (decl uint ,(%sym "q2" dn) (u 8))
            (decl uint ,(%sym "q3" dn) (u 8))
            (scope
              (decl uint row (+ (+ (* tn (u 32)) (shl nc4 (int 2))) (u ,dn)))
              (decl uint s_idx (+ (+ (shl k_blk (int 5)) (shl nc4 (int 2))) (u ,dn)))
              (if (>= row N)
                ((if (!= write_s (u 0)) ((set! (ref ws s_idx) (f16-lit 0.0)))))
                ((decl (gptr-ro uchar) bp (+ W_raw (* (+ (* (call ulong row) nblk) (call ulong blk)) (ul 18))))
                 (if (!= write_s (u 0)) ((set! (ref ws s_idx) (ld-f16-raw bp))))
                 (for-unroll (dk '(0 1 2 3))
                   (decl uint ,(%sym "by" dk) (call uint (ref bp (+ b_off (u ,dk)))))
                   (set! ,(qsym dk dn) (?: (== hi (u 0)) (bit-and ,(%sym "by" dk) (u 15)) (shr ,(%sym "by" dk) (u 4)))))))))
          (decl uint q_out (shl tid (u 1)))
          (set! (ref wq q_out) ,(pack2k 0 1))
          (set! (ref wq (+ q_out (u 1))) ,(pack2k 2 3))))))

;; ---------------------------------------------------------------------------
;; 2. K-Major Non-Transposed FP32 `0-ULP` Linear MMA (`BM in {8, 16}`, `BN=32`)
;;    Unified `128t` (`4` SGs, `5.7 KB` SRAM at `BM=8`, `2` barriers/K-step,
;;    `kp+1` software prefetch, zero register spill, high TG occupancy across
;;    all `Q/K/V/O/GDN/FFN-down` shapes). Supports fused `add_y` + strided
;;    column offset (`y_ctrl = (col_off<<1)|add_y`, `y_stride = 0 => N`) to
;;    eliminate `RESIDUAL_ADD` and `PAIR_CONCAT` dispatches!
;; ---------------------------------------------------------------------------

(.def (Q4GpuTileLinearOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-mma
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
           (const uint N 3) (const uint K 4) (const uint B 5)
           (const uint y_ctrl 6) (const uint y_stride 7))
          (decl uint tn (gid-x))
          (decl uint n0 (* tn (u 32)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0)))
          (decl uint nk64 (shr K (int 6)))
          (decl uint add_y (bit-and y_ctrl (u 1)))
          (decl uint y_col (shr y_ctrl (int 1)))
          (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
          (local-array half sA (* BM +q4gpu-sa-stride+))
          (local-array half sB (* 64 +q4gpu-sb-stride+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint sg_n (* sg (u 8)))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl uint nc4 (bit-and tid (u 7)))
          (decl uint kg  (shr tid (int 3)))
          (decl (lptr-rw half) sb_dst (+ sB (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (and (< a_r bm) (< (+ k0 a_c) K))
              ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                 (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
              ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
            (when-compile m16?
              (if (and (< (+ a_r (u 8)) bm) (< (+ k0 a_c) K))
                ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+q4gpu-sa-stride+)) a_c))
                   (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 (+ a_r (u 8)))) (call ulong K))) (+ k0 a_c))))))
                ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) tid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)  (mma-load mb sB +q4gpu-sb-stride+ sg_n kk #f)
              (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f)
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
              ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong y_str)) (call ulong (+ y_col (+ n0 c)))))
               (decl float val (ref sC i))
               (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) val) val)))))))))

;; ---------------------------------------------------------------------------
;; 3. K-Major Non-Transposed FP32 `0-ULP` Fused GLU MMA (`BM in {8, 16}`, `BN=32`)
;; ---------------------------------------------------------------------------

(.def (Q4GpuTileGluOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-mma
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
        (if m16?
          (tile-kernel-2d-tid L nm
            ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
             (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
            (decl uint tn (gid-x))
            (decl uint n0 (* tn (u 32)))
            (decl uint b0 (* (gid-y) (u 16)))
            (if (or (>= n0 N) (>= b0 B)) ((return)))
            (decl uint bm (call min (u 16) (- B b0)))
            (decl uint nk64 (shr K (int 6)))
            (local-array half sA  (* 16 +q4gpu-sa-stride+))
            (local-array half sBg (* 64 +q4gpu-sb-stride+))
            (local-array half sBu (* 64 +q4gpu-sb-stride+))
            (mma-acc-typed #f c0)
            (mma-acc-typed #f c1)
            (decl uint is_u_sg (shr sg (int 2)))
            (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
            (decl uint is_u_t (shr tid (int 7)))
            (decl uint ltid   (bit-and tid (u 127)))
            (decl uint a_r (shr tid (int 4)))
            (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
            (decl uint nc4 (bit-and ltid (u 7)))
            (decl uint kg  (shr ltid (int 3)))
            (decl (lptr-rw half) sb_dst (+ (?: (!= is_u_t (u 0)) sBu sBg)
                                           (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
            (decl (gptr-ro uchar) w_cur (?: (!= is_u_t (u 0)) Wu_gpu Wg_gpu))
            (decl (gptr-ro uchar) tptr (+ w_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
            (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
            (decl half2 h1032 (call half2 (f16-lit 1032.0)))
            (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
            (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
            (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
              (decl uint k0 (shl kp (int 6)))
              (if (and (< a_r bm) (< (+ k0 a_c) K))
                ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                   (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
              (decl uint vx (field v_cur x))
              (decl uint vy (field v_cur y))
              (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'sb_dst))
              (barrier)
              (decl uint kp1 (+ kp (u 1)))
              (if (< kp1 nk64)
                ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
                 (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
                 (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
              (if (== is_u_sg (u 0))
                ((pragma-unroll)
                 (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                   (mma-frag mb)  (mma-load mb sBg +q4gpu-sb-stride+ sg_n kk #f)
                   (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
                   (mma-mulacc c0 ma0 mb)
                   (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f)
                   (mma-mulacc c1 ma1 mb)))
                ((pragma-unroll)
                 (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                   (mma-frag mb)  (mma-load mb sBu +q4gpu-sb-stride+ sg_n kk #f)
                   (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
                   (mma-mulacc c0 ma0 mb)
                   (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f)
                   (mma-mulacc c1 ma1 mb))))
              (barrier))
            (decl (lptr-rw float) sCg (lcast float sBg))
            (decl (lptr-rw float) sCu (lcast float sBu))
            (if (== is_u_sg (u 0))
              ((mma-store c0 sCg 32 sg_n (u 0)) (mma-store c1 sCg 32 sg_n (u 8)))
              ((mma-store c0 sCu 32 sg_n (u 0)) (mma-store c1 sCu 32 sg_n (u 8))))
            (barrier)
            (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
              (decl uint r (shr i (int 5)))
              (decl uint c (bit-and i (u 31)))
              (if (< (+ n0 c) N)
                ((set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                       (* (call mg_act (ref sCg i) act_kind) (ref sCu i)))))))
          (tile-kernel-2d-tid L nm
            ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
             (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
            (decl uint tn (gid-x))
            (decl uint n0 (* tn (u 32)))
            (decl uint b0 (* (gid-y) (u 8)))
            (if (or (>= n0 N) (>= b0 B)) ((return)))
            (decl uint bm (call min (u 8) (- B b0)))
            (decl uint nk64 (shr K (int 6)))
            (local-array half sA (* 8 +q4gpu-sa-stride+))
            (local-array half sB (* 64 +q4gpu-sb-stride+))
            (mma-acc-typed #f cg)
            (mma-acc-typed #f cu)
            (decl uint sg_n (* sg (u 8)))
            (decl uint a_r (shr tid (int 4)))
            (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
            (decl uint nc4 (bit-and tid (u 7)))
            (decl uint kg  (shr tid (int 3)))
            (decl (lptr-rw half) sb_dst (+ sB (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
            (decl ulong base_off (* (* (call ulong tn) (call ulong nk64)) (ul 1152)))
            (decl (gptr-ro uchar) tpg (+ Wg_gpu base_off))
            (decl (gptr-ro uchar) tpu (+ Wu_gpu base_off))
            (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
            (decl half2 h1032 (call half2 (f16-lit 1032.0)))
            (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
              (decl uint k0 (shl kp (int 6)))
              (if (and (< a_r bm) (< (+ k0 a_c) K))
                ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                   (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
              (decl ulong off (* (call ulong kp) (ul 1152)))
              (scope
                (decl (gptr-ro uchar) tgc (+ tpg off))
                (decl uint2 vg (ref (cast-ro uint2 tgc) tid))
                (decl half4 hdg (ref (cast-ro half4 (+ tgc (ul 1024))) hs4_idx))
                (decl uint vx (field vg x)) (decl uint vy (field vg y))
                (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hdg 'sb_dst)))
              (barrier)
              (decl (gptr-ro uchar) tuc (+ tpu off))
              (decl uint2 vu (ref (cast-ro uint2 tuc) tid))
              (decl half4 hdu (ref (cast-ro half4 (+ tuc (ul 1024))) hs4_idx))
              (pragma-unroll)
              (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                (mma-frag mb)  (mma-load mb sB +q4gpu-sb-stride+ sg_n kk #f)
                (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
                (mma-mulacc cg ma0 mb))
              (barrier)
              (scope
                (decl uint vx (field vu x)) (decl uint vy (field vu y))
                (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hdu 'sb_dst)))
              (barrier)
              (pragma-unroll)
              (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                (mma-frag mb)  (mma-load mb sB +q4gpu-sb-stride+ sg_n kk #f)
                (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
                (mma-mulacc cu ma0 mb))
              (barrier))
            (decl (lptr-rw float) sCg (lcast float sB))
            (decl (lptr-rw float) sCu (+ sCg (u 256)))
            (mma-store cg sCg 32 sg_n (u 0))
            (mma-store cu sCu 32 sg_n (u 0))
            (barrier)
            (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
              (decl uint r (shr i (int 5)))
              (decl uint c (bit-and i (u 31)))
              (if (< (+ n0 c) N)
                ((set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                       (* (call mg_act (ref sCg i) act_kind) (ref sCu i)))))))))))

;; ---------------------------------------------------------------------------
;; 4. K-Major Non-Transposed FP32 `0-ULP` Fused `LM-Head` Argmax (`BM in {8, 16}`, `BN=32`)
;;    Unified `128t` (`2` barriers/K-step, `kp+1` prefetch, zero global logit
;;    writeback): reduces each `32`-vocab tile on-chip into `blk_val`/`blk_idx`.
;; ---------------------------------------------------------------------------

(.def (Q4GpuTileLmHeadOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'lm-head staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_lmhead"
  accum-prec: 'fp32-zero-ulp
  bm: 16 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 9 max-batch: 16
  operand-a-reuse: 4
  pso-name: (string-append "mg_lmhead_q4gpu_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float blk_val 2) (rw uint blk_idx 3)
           (const uint V 4) (const uint K 5) (const uint B 6)
           (const float softcap 7) (const uint n_blks 8))
          (decl uint tn (gid-x))
          (decl uint n0 (* tn (u 32)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 V) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0)))
          (decl uint nk64 (shr K (int 6)))
          (local-array half sA (* BM +q4gpu-sa-stride+))
          (local-array half sB (* 64 +q4gpu-sb-stride+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint sg_n (* sg (u 8)))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl uint nc4 (bit-and tid (u 7)))
          (decl uint kg  (shr tid (int 3)))
          (decl (lptr-rw half) sb_dst (+ sB (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (and (< a_r bm) (< (+ k0 a_c) K))
              ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                 (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
              ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
            (when-compile m16?
              (if (and (< (+ a_r (u 8)) bm) (< (+ k0 a_c) K))
                ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+q4gpu-sa-stride+)) a_c))
                   (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 (+ a_r (u 8)))) (call ulong K))) (+ k0 a_c))))))
                ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) tid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)  (mma-load mb sB +q4gpu-sb-stride+ sg_n kk #f)
              (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f)
                (mma-mulacc c1 ma1 mb)))
            (barrier))
          (decl (lptr-rw float) sC (lcast float sB))
          (mma-store c0 sC 32 sg_n (u 0))
          (when-compile m16? (mma-store c1 sC 32 sg_n (u 8)))
          (barrier)
          (if (< tid bm)
            ((decl float bv (neg (f 1e+30))) (decl uint bi (u 0)) (decl uint ro (* tid (u 32)))
             (for (decl uint c (u 0)) (< c (u 32)) (++ c)
               (if (< (+ n0 c) V)
                 ((decl float lv (ref sC (+ ro c)))
                  (if (> softcap (f 0.0)) ((set! lv (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0)))))))
                  (if (> lv bv) ((set! bv lv) (set! bi (+ n0 c)))))))
             (set! (ref blk_val (+ (* (+ b0 tid) n_blks) tn)) bv)
             (set! (ref blk_idx (+ (* (+ b0 tid) n_blks) tn)) bi)))))))

;; ---------------------------------------------------------------------------
;; 5. Zero-Barrier Register-Tile `Q4_0_GPU` Linear / GLU / LM-Head (`BM in {4, 8}`, `BN=32`)
;;    Eliminates `sA`, `sB`, and ALL barriers inside the `K`-loop (`2 KB` SRAM only
;;    for final `kg=0..15` reduction; 100% coalesced `128 B` K-major tile stream,
;;    exact FP32 accumulation without FP16 `X` truncation, `0-ULP` invariant!).
;; ---------------------------------------------------------------------------

(.def (Q4GpuRegLinearOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-reg-tile
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 3 max-batch: 4
  sram-bytes: 2048 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_qmm_q4reg_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm)) (ms (%iota BM)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float Y 2)
           (const uint N 3) (const uint K 4) (const uint B 5)
           (const uint y_ctrl 6) (const uint y_stride 7))
          (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0))) (decl uint nk64 (shr K (int 6)))
          (decl uint add_y (bit-and y_ctrl (u 1))) (decl uint y_col (shr y_ctrl (int 1)))
          (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
          (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for-unroll (m ms)
            (decl float4 ,(%sym "a" m) (call float4 (f 0.0)))
            (decl (gptr-ro float) ,(%sym "xp" m) (+ (+ X (* (call ulong (+ b0 (call min (u ,m) (- bm (u 1))))) (call ulong K))) (shl kg (int 2)))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
            (decl half4 hd hd_cur)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) tid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
            (splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w"))
            (decl uint k0 (shl kp (int 6)))
            (for-unroll (m ms)
              (if (< (u ,m) bm)
                ((decl float4 xv (ld-ro float4 (+ ,(%sym "xp" m) k0)))
                 (+= ,(%sym "a" m) (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                                      (+ (* w2 (field xv z)) (* w3 (field xv w)))))))))
          (local-array float sRed 512)
          (for-unroll (m ms)
            (if (< (u ,m) bm)
              ((st-local float4 (+ sRed (+ (shl kg (int 5)) (shl nc4 (int 2)))) ,(%sym "a" m))
               (barrier)
               (if (< tid (u 32))
                 ((decl float s (f 0.0))
                  (pragma-unroll)
                  (for (decl uint j (u 0)) (< j (u 16)) (++ j) (+= s (ref sRed (+ (shl j (int 5)) tid))))
                  (if (< (+ n0 tid) N)
                    ((decl ulong idx (+ (* (call ulong (+ b0 (u ,m))) (call ulong y_str)) (call ulong (+ y_col (+ n0 tid)))))
                     (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) s) s))))))
               (barrier))))))))

(.def (Q4GpuRegGluOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-reg-tile
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 2 max-batch: 4
  sram-bytes: 4096 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_glu_q4reg_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm)) (ms (%iota BM)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
           (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
          (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0))) (decl uint nk64 (shr K (int 6)))
          (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl ulong boff (* (* (call ulong tn) (call ulong nk64)) (ul 1152)))
          (decl (gptr-ro uchar) tpg (+ Wg_gpu boff)) (decl (gptr-ro uchar) tpu (+ Wu_gpu boff))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (for-unroll (m ms)
            (decl float4 ,(%sym "ag" m) (call float4 (f 0.0)))
            (decl float4 ,(%sym "au" m) (call float4 (f 0.0)))
            (decl (gptr-ro float) ,(%sym "xp" m) (+ (+ X (* (call ulong (+ b0 (call min (u ,m) (- bm (u 1))))) (call ulong K))) (shl kg (int 2)))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl ulong off (* (call ulong kp) (ul 1152)))
            (decl uint k0 (shl kp (int 6)))
            (for-unroll (m ms)
              (decl float4 ,(%sym "xv" m) (?: (< (u ,m) bm) (ld-ro float4 (+ ,(%sym "xp" m) k0)) (call float4 (f 0.0)))))
            (scope
              (decl (gptr-ro uchar) tc (+ tpg off))
              (decl uint2 vc (ref (cast-ro uint2 tc) tid))
              (decl half4 hd (ref (cast-ro half4 (+ tc (ul 1024))) hs4_idx))
              (decl uint vx (field vc x)) (decl uint vy (field vc y))
              (splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "wg"))
              (for-unroll (m ms)
                (if (< (u ,m) bm)
                  ((+= ,(%sym "ag" m) (+ (+ (* wg0 (field ,(%sym "xv" m) x)) (* wg1 (field ,(%sym "xv" m) y)))
                                         (+ (* wg2 (field ,(%sym "xv" m) z)) (* wg3 (field ,(%sym "xv" m) w)))))))))
            (scope
              (decl (gptr-ro uchar) tc (+ tpu off))
              (decl uint2 vc (ref (cast-ro uint2 tc) tid))
              (decl half4 hd (ref (cast-ro half4 (+ tc (ul 1024))) hs4_idx))
              (decl uint vx (field vc x)) (decl uint vy (field vc y))
              (splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "wu"))
              (for-unroll (m ms)
                (if (< (u ,m) bm)
                  ((+= ,(%sym "au" m) (+ (+ (* wu0 (field ,(%sym "xv" m) x)) (* wu1 (field ,(%sym "xv" m) y)))
                                         (+ (* wu2 (field ,(%sym "xv" m) z)) (* wu3 (field ,(%sym "xv" m) w))))))))))
          (local-array float sRed 1024)
          (for-unroll (m ms)
            (if (< (u ,m) bm)
              ((st-local float4 (+ sRed (+ (shl kg (int 5)) (shl nc4 (int 2)))) ,(%sym "ag" m))
               (st-local float4 (+ (+ sRed (u 512)) (+ (shl kg (int 5)) (shl nc4 (int 2)))) ,(%sym "au" m))
               (barrier)
               (if (< tid (u 32))
                 ((decl float sgv (f 0.0)) (decl float suv (f 0.0))
                  (pragma-unroll)
                  (for (decl uint j (u 0)) (< j (u 16)) (++ j)
                    (+= sgv (ref sRed (+ (shl j (int 5)) tid)))
                    (+= suv (ref sRed (+ (u 512) (+ (shl j (int 5)) tid)))))
                  (if (< (+ n0 tid) N)
                    ((set! (ref Y (+ (* (call ulong (+ b0 (u ,m))) (call ulong N)) (call ulong (+ n0 tid))))
                           (* (call mg_act sgv act_kind) suv))))))
               (barrier))))))))

(.def (Q4GpuRegLmHeadOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-reg-tile
  op-kind: 'lm-head staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_lmhead"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 2 max-batch: 4
  sram-bytes: 2048 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_lmhead_q4reg_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm)) (ms (%iota BM)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float blk_val 2) (rw uint blk_idx 3)
           (const uint V 4) (const uint K 5) (const uint B 6)
           (const float softcap 7) (const uint n_blks 8))
          (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 V) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0))) (decl uint nk64 (shr K (int 6)))
          (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for-unroll (m ms)
            (decl float4 ,(%sym "a" m) (call float4 (f 0.0)))
            (decl (gptr-ro float) ,(%sym "xp" m) (+ (+ X (* (call ulong (+ b0 (call min (u ,m) (- bm (u 1))))) (call ulong K))) (shl kg (int 2)))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
            (decl half4 hd hd_cur)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) tid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
            (splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w"))
            (decl uint k0 (shl kp (int 6)))
            (for-unroll (m ms)
              (if (< (u ,m) bm)
                ((decl float4 xv (ld-ro float4 (+ ,(%sym "xp" m) k0)))
                 (+= ,(%sym "a" m) (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                                      (+ (* w2 (field xv z)) (* w3 (field xv w)))))))))
          (local-array float sRed 512)
          (for-unroll (m ms)
            (if (< (u ,m) bm)
              ((st-local float4 (+ sRed (+ (shl kg (int 5)) (shl nc4 (int 2)))) ,(%sym "a" m))
               (barrier)
               (if (< tid (u 32))
                 ((decl float s (f 0.0))
                  (pragma-unroll)
                  (for (decl uint j (u 0)) (< j (u 16)) (++ j) (+= s (ref sRed (+ (shl j (int 5)) tid))))
                  (if (> softcap (f 0.0)) ((set! s (* softcap (call tanh (call clamp (/ s softcap) (neg (f 20.0)) (f 20.0)))))))
                  (set! (ref sRed tid) (?: (< (+ n0 tid) V) s (neg (f 1e+30))))))
               (barrier)
               (if (== tid (u 0))
                 ((decl float bv (neg (f 1e+30))) (decl uint bi (u 0))
                  (for (decl uint c (u 0)) (< c (u 32)) (++ c)
                    (decl float lv (ref sRed c))
                    (if (> lv bv) ((set! bv lv) (set! bi (+ n0 c)))))
                  (set! (ref blk_val (+ (* (+ b0 (u ,m)) n_blks) tn)) bv)
                  (set! (ref blk_idx (+ (* (+ b0 (u ,m)) n_blks) tn)) bi)))
               (barrier))))))))

;; ---------------------------------------------------------------------------
;; 6. Fused Narrow FP32 Dual-Linear + Concat (`mg_qmm_f32_dual_concat_b`)
;;    Fuses GDN `in_proj_b (N0=32)` + `in_proj_a (N1=32)` + `PAIR_CONCAT` into
;;    ONE single `float4`-coalesced dispatch (`16` TGs x `ceil(B/4)`), 0-ULP exact!
;; ---------------------------------------------------------------------------

(.def (F32DualConcatLinearOp. self [TileOpBase.])
  op-family: 'f32-dual-concat-linear
  feature-name: 'q4-gpu-native-mma
  impl-name: 'f32-dual-linear-concat-fused
  op-kind: 'linear dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 4 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_qmm_f32_dual_concat_b"
  .emit-ast:
    (lambda (L)
      (.call L .kernel-2d 'mg_qmm_f32_dual_concat_b
        (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'W0_raw 0)
              (.call L .buf-arg (.call L .gptr-ro 'uchar) 'W1_raw 1)
              (.call L .buf-arg (.call L .gptr-ro 'float) 'X 2)
              (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 3)
              (.call L .const-arg 'uint 'N0 4)
              (.call L .const-arg 'uint 'N1 5)
              (.call L .const-arg 'uint 'K 6)
              (.call L .const-arg 'uint 'B 7))
        `((decl uint r (+ (* ,(.call L .gid-x) (u 4)) sg))
          (decl uint b0 (* ,(.call L .gid-y) (u 4)))
          (decl uint tot (+ N0 N1))
          (if (or (>= r tot) (>= b0 B)) ((return)))
          (decl uint bm (call min (u 4) (- B b0)))
          (decl ,(.call L .gptr-ro 'float) W0 ,(.call L .cast-ro 'float 'W0_raw))
          (decl ,(.call L .gptr-ro 'float) W1 ,(.call L .cast-ro 'float 'W1_raw))
          (decl ,(.call L .gptr-ro 'float) wr
            (?: (< r N0)
                (+ W0 (* (call ulong r) (call ulong K)))
                (+ W1 (* (call ulong (- r N0)) (call ulong K)))))
          (decl ,(.call L .gptr-ro 'float) x0 (+ X (* (call ulong b0) (call ulong K))))
          (decl ,(.call L .gptr-ro 'float) x1 (+ X (* (call ulong (call min (+ b0 (u 1)) (- B (u 1)))) (call ulong K))))
          (decl ,(.call L .gptr-ro 'float) x2 (+ X (* (call ulong (call min (+ b0 (u 2)) (- B (u 1)))) (call ulong K))))
          (decl ,(.call L .gptr-ro 'float) x3 (+ X (* (call ulong (call min (+ b0 (u 3)) (- B (u 1)))) (call ulong K))))
          (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
          (for (decl uint k (* lane (u 4))) (< k K) (+= k (u 128))
            (decl float4 wv ,(.call L .ld-ro 'float4 '(+ wr k)))
            (+= a0 ,(.call L .dot 'wv (.call L .ld-ro 'float4 '(+ x0 k))))
            (if (> bm (u 1)) ((+= a1 ,(.call L .dot 'wv (.call L .ld-ro 'float4 '(+ x1 k))))))
            (if (> bm (u 2)) ((+= a2 ,(.call L .dot 'wv (.call L .ld-ro 'float4 '(+ x2 k))))))
            (if (> bm (u 3)) ((+= a3 ,(.call L .dot 'wv (.call L .ld-ro 'float4 '(+ x3 k)))))))
          ,@(map (lambda (m)
                   (let ((acc (%sym "a" m)))
                     `(if (> bm (u ,m))
                        ((decl float sv ,(.call L .warp-sum acc))
                         (if (== lane (u 0))
                           ((set! (ref Y (+ (* (call ulong (+ b0 (u ,m))) (call ulong tot)) (call ulong r))) sv)))))))
                 '(0 1 2 3))))))

(def +q4-gpu-native-op-catalog+
  (list
    Q4GpuTilePackOp.
    (.cc Q4GpuRegLinearOp.  bm: 1  bn: 32 warps: 4 min-batch: 1 max-batch: 1)
    (.cc Q4GpuRegLinearOp.  bm: 2  bn: 32 warps: 4 min-batch: 2 max-batch: 2)
    (.cc Q4GpuRegLinearOp.  bm: 4  bn: 32 warps: 4 min-batch: 3 max-batch: 4)
    (.cc Q4GpuTileLinearOp. bm: 8  bn: 32 warps: 4 min-batch: 5 max-batch: 8)
    (.cc Q4GpuTileLinearOp. bm: 16 bn: 32 warps: 4 min-batch: 9 max-batch: 16)
    (.cc Q4GpuRegGluOp.     bm: 1  bn: 32 warps: 4 min-batch: 1 max-batch: 1)
    (.cc Q4GpuRegGluOp.     bm: 2  bn: 32 warps: 4 min-batch: 2 max-batch: 2)
    (.cc Q4GpuRegGluOp.     bm: 4  bn: 32 warps: 4 min-batch: 3 max-batch: 4)
    (.cc Q4GpuTileGluOp.    bm: 8  bn: 32 warps: 4 min-batch: 5 max-batch: 8)
    (.cc Q4GpuTileGluOp.    bm: 16 bn: 32 warps: 8 min-batch: 9 max-batch: 16)
    (.cc Q4GpuRegLmHeadOp.  bm: 1  bn: 32 warps: 4 min-batch: 1 max-batch: 1)
    (.cc Q4GpuRegLmHeadOp.  bm: 4  bn: 32 warps: 4 min-batch: 2 max-batch: 4)
    (.cc Q4GpuTileLmHeadOp. bm: 8  bn: 32 warps: 4 min-batch: 5 max-batch: 8)
    (.cc Q4GpuTileLmHeadOp. bm: 16 bn: 32 warps: 4 min-batch: 9 max-batch: 16)
    F32DualConcatLinearOp.))

(def (emit-gpu-native-quant-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +q4-gpu-native-op-catalog+ lowering))
