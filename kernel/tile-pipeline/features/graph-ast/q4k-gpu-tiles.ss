;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable GPU-Native Lossless K-Major Pre-Transposed `Q4_K_GPU`
;;; Repack & Non-Transposed FP32 `0-ULP` Narrow/Wide-Batch MMA Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/q4k-gpu-tiles.ss`).
;;;
;;; Contiguous `1,280 B` (`10 x 128 B` cache-line-aligned) Lossless K-Major Tile:
;;;   For each `(tn in 0..ceil(N/32)-1, kp in 0..K/64-1)` tile (`tidx = tn*nk64 + kp`):
;;;     `tbase = W_gpu + tidx * 1280ul`
;;;     - `[0 .. 1024)`:    `128` contiguous `uint2` (`8` cache lines) in exact
;;;                         `ltid = 0..127` order, pre-swizzled for `0x64006400 - 1024.0`
;;;                         nibble recovery directly into K-major `sB[64][36]`.
;;;     - `[1024 .. 1152)`: `16` contiguous `half4` pre-decoded `ds = d * sc` scales.
;;;     - `[1152 .. 1280)`: `16` contiguous `half4` pre-decoded `ndm = -(dm * m)` mins.
;;;
;;; Formally certified by `dev/proofs/lean/Q4kGpuTileRepackAndDequantSafety.lean`
;;; and `dev/proofs/quint/q4k_gpu_tile_repack_spec.qnt`.
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles)

(export
  +q4kgpu-tile-q-bytes+
  +q4kgpu-tile-ds-bytes+
  +q4kgpu-tile-ndm-bytes+
  +q4kgpu-tile-total-bytes+
  emit-q4k-gpu-unpack-ktrans-u2
  Q4kGpuTilePackOp.
  Q4kGpuTileLinearOp.
  Q4kGpuTileGluOp.
  Q4kGpuTileMultiProjOp.
  Q4kGpuSplitKLinearOp.
  +q4k-gpu-op-catalog+
  emit-q4k-gpu-tiles-ast)

(def +q4kgpu-tile-q-bytes+     1024)
(def +q4kgpu-tile-ds-bytes+     128)
(def +q4kgpu-tile-ndm-bytes+    128)
(def +q4kgpu-tile-total-bytes+ 1280)

;; Unpack K-major pre-swizzled `uint2 (vx, vy)` + `half4 hd` + `half4 hm` into 4
;; consecutive `k`-rows of `sB[64][36]` (`half4` coalesced stores, `q * ds + ndm`).
(def (emit-q4k-gpu-unpack-ktrans-u2 L vx-sym vy-sym hd-sym hm-sym dst-expr)
  (let ((pair (lambda (v sh)
                (let ((shifted (if (= sh 0) v `(shr ,v (u ,sh)))))
                  `(- ,(.call L .u32-as-f16x2
                         `(bit-or (bit-and ,shifted (u 983055))
                                  (u 1677747200)))
                      h1024)))))
    (tile-ir-stmts L
      (st-local half4 ,dst-expr
        (+ (* (call half4 ,(pair vx-sym 0) ,(pair vx-sym 4)) ,hd-sym) ,hm-sym))
      (st-local half4 (+ ,dst-expr (u ,+q4gpu-sb-stride+))
        (+ (* (call half4 ,(pair vx-sym 8) ,(pair vx-sym 12)) ,hd-sym) ,hm-sym))
      (st-local half4 (+ ,dst-expr (u ,(fx* 2 +q4gpu-sb-stride+)))
        (+ (* (call half4 ,(pair vy-sym 0) ,(pair vy-sym 4)) ,hd-sym) ,hm-sym))
      (st-local half4 (+ ,dst-expr (u ,(fx* 3 +q4gpu-sb-stride+)))
        (+ (* (call half4 ,(pair vy-sym 8) ,(pair vy-sym 12)) ,hd-sym) ,hm-sym)))))

;; ---------------------------------------------------------------------------
;; 1. One-Shot Cold-Arena Lossless K-Major `1,280 B` `Q4_K` Tile Repacker
;; ---------------------------------------------------------------------------

(.def (Q4kGpuTilePackOp. self [TileOpBase.])
  op-family: 'q4k-gpu-tile-pack
  feature-name: 'q4k-gpu-native-layout
  impl-name: 'q4k-gpu-ktrans-preswizzle-pack
  op-kind: 'pack dtype-sym: 'q4_k qname: "q4_k" pso-prefix: "mg_pack"
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_pack_q4k_gpu_tile"
  .emit-ast:
    (lambda (L)
      (let* ((qsym (lambda (dk dn) (string->symbol (string-append "q" (number->string dk) (number->string dn)))))
             (pack2k (lambda (ka kb)
                       `(bit-or
                          (bit-or (bit-or ,(qsym ka 0) (shl ,(qsym ka 1) (u 16)))
                                  (bit-or (shl ,(qsym ka 2) (u 4)) (shl ,(qsym ka 3) (u 20))))
                          (bit-or (bit-or (shl ,(qsym kb 0) (u 8)) (shl ,(qsym kb 1) (u 24)))
                                  (bit-or (shl ,(qsym kb 2) (u 12)) (shl ,(qsym kb 3) (u 28))))))))
        (tile-kernel-2d-tid L 'mg_pack_q4k_gpu_tile
          ((ro uchar W_raw 0) (rw uchar W_gpu 1) (const uint N 2) (const uint K 3))
          (decl uint tn (gid-x))
          (decl uint kp (gid-y))
          (decl uint nt32 (shr (+ N (u 31)) (int 5)))
          (decl uint nk64 (shr K (int 6)))
          (if (or (>= tn nt32) (>= kp nk64)) ((return)))
          (decl ulong tidx (+ (* (call ulong tn) (call ulong nk64)) (call ulong kp)))
          (decl uint nc4    (bit-and tid (u 7)))
          (decl uint kg     (shr tid (int 3)))
          (decl uint k_blk  (shr tid (int 6)))
          (decl uint sb_blk (shr kp (int 2)))
          (decl uint pair   (bit-and kp (u 3)))
          (decl uint sub    (bit-or (shl pair (u 1)) k_blk))
          (decl uint b_off  (+ (+ (u 16) (shl pair (int 5))) (shl (bit-and kg (u 7)) (int 2))))
          (decl ulong nsb   (call ulong (shr K (int 8))))
          (decl uint write_s (?: (== (bit-and kg (u 7)) (u 0)) (u 1) (u 0)))
          (decl (gptr-rw uchar) tbase (+ W_gpu (* tidx (ul 1280))))
          (decl (gptr-rw uint)  wq (cast (gptr-rw uint) tbase))
          (decl (gptr-rw half)  ws (cast (gptr-rw half) (+ tbase (ul 1024))))
          (decl (gptr-rw half)  wm (cast (gptr-rw half) (+ tbase (ul 1152))))
          (for-unroll (dn '(0 1 2 3))
            (decl uint ,(%sym "q0" dn) (u 0))
            (decl uint ,(%sym "q1" dn) (u 0))
            (decl uint ,(%sym "q2" dn) (u 0))
            (decl uint ,(%sym "q3" dn) (u 0))
            (scope
              (decl uint row   (+ (+ (* tn (u 32)) (shl nc4 (int 2))) (u ,dn)))
              (decl uint s_idx (+ (+ (shl k_blk (int 5)) (shl nc4 (int 2))) (u ,dn)))
              (if (>= row N)
                ((if (!= write_s (u 0))
                   ((set! (ref ws s_idx) (f16-lit 0.0))
                    (set! (ref wm s_idx) (f16-lit 0.0)))))
                ((decl (gptr-ro uchar) bp (+ W_raw (* (+ (* (call ulong row) nsb) (call ulong sb_blk)) (ul 144))))
                 (if (!= write_s (u 0))
                   ((decl float d_val  (f16->f32 (ld-f16-raw bp)))
                    (decl float dm_val (f16->f32 (ld-f16-raw (+ bp (u 2)))))
                    (decl uint sc_u (?: (< sub (u 4))
                                        (bit-and (call uint (ref bp (+ (u 4) sub))) (u 63))
                                        (bit-or (bit-and (call uint (ref bp (+ (u 8) sub))) (u 15))
                                                (shl (shr (call uint (ref bp sub)) (u 6)) (u 4)))))
                    (decl uint m_u  (?: (< sub (u 4))
                                        (bit-and (call uint (ref bp (+ (u 8) sub))) (u 63))
                                        (bit-or (shr (call uint (ref bp (+ (u 8) sub))) (u 4))
                                                (shl (shr (call uint (ref bp (+ (u 4) sub))) (u 6)) (u 4)))))
                    (set! (ref ws s_idx) (call half (* d_val (call float sc_u))))
                    (set! (ref wm s_idx) (call half (neg (* dm_val (call float m_u)))))))
                 (for-unroll (dk '(0 1 2 3))
                   (decl uint ,(%sym "by" dk) (call uint (ref bp (+ b_off (u ,dk)))))
                   (set! ,(qsym dk dn) (?: (== k_blk (u 0)) (bit-and ,(%sym "by" dk) (u 15)) (shr ,(%sym "by" dk) (u 4)))))))))
          (decl uint q_out (shl tid (u 1)))
          (set! (ref wq q_out) ,(pack2k 0 1))
          (set! (ref wq (+ q_out (u 1))) ,(pack2k 2 3))))))

;; ---------------------------------------------------------------------------
;; 2. `256t` Dual-N `BN=64` Shared-`sA` Non-Transposed FP32 `0-ULP` Linear MMA
;;    (`BM in {8, 16}`, `BK=64`, `Q4_K_GPU` `1,280 B` tiles)
;; ---------------------------------------------------------------------------

(.def (Q4kGpuTileLinearOp. self [TileOpBase.])
  op-family: 'q4k-gpu-native-mma
  feature-name: 'q4k-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_k qname: "q4_k" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 16 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 9 max-batch: 16
  operand-a-reuse: 8
  pso-name: (string-append "mg_qmm_q4kgpu_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float Y 2)
           (const uint N 3) (const uint K 4) (const uint B 5)
           (const uint y_ctrl 6) (const uint y_stride 7))
          (decl uint gx (gid-x))
          (decl uint n0_base (shl gx (int 6)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0_base N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0)))
          (decl uint nt32 (shr (+ N (u 31)) (int 5)))
          (decl uint nk64 (shr K (int 6)))
          (decl uint add_y (bit-and y_ctrl (u 1)))
          (decl uint y_col (shr y_ctrl (int 1)))
          (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
          (local-array half sA  (* BM +q4gpu-sa-stride+))
          (local-array half sB0 (* 64 +q4gpu-sb-stride+))
          (local-array half sB1 (* 64 +q4gpu-sb-stride+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint is_n1_sg (shr sg (int 2)))
          (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
          (decl uint is_n1 (shr tid (int 7)))
          (decl uint ltid  (bit-and tid (u 127)))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl uint nc4 (bit-and ltid (u 7)))
          (decl uint kg  (shr ltid (int 3)))
          (decl uint tn_safe (call min (+ (shl gx (int 1)) is_n1) (- nt32 (u 1))))
          (decl (lptr-rw half) sb_dst (+ (?: (!= is_n1 (u 0)) sB1 sB0)
                                         (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn_safe) (call ulong nk64)) (ul 1280))))
          (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
          (decl half2 h1024 (call half2 (f16-lit 1024.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (decl half4 hm_cur (ref (cast-ro half4 (+ tptr (ul 1152))) hs4_idx))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (< a_r (u ,BM))
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                    (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (emit-q4k-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'hm_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1280))))
               (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))
               (set! hm_cur (ref (cast-ro half4 (+ tnx (ul 1152))) hs4_idx))))
            (decl (lptr-rw half) sb_my (?: (!= is_n1_sg (u 0)) sB1 sB0))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)  (mma-load mb sb_my +q4gpu-sb-stride+ sg_n kk #f)
              (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f)
                (mma-mulacc c1 ma1 mb)))
            (barrier))
          (decl (lptr-rw float) sC0 (lcast float sB0))
          (decl (lptr-rw float) sC1 (lcast float sB1))
          (if (== is_n1_sg (u 0))
            ((mma-store c0 sC0 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sC0 32 sg_n (u 8))))
            ((mma-store c0 sC1 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sC1 32 sg_n (u 8)))))
          (barrier)
          (for (decl uint i tid) (< i (* bm (u 64))) (+= i (u 256))
            (decl uint r   (shr i (int 6)))
            (decl uint c64 (bit-and i (u 63)))
            (if (< (+ n0_base c64) N)
              ((decl uint c32 (bit-and c64 (u 31)))
               (decl uint si  (+ (shl r (int 5)) c32))
               (decl float val (?: (>= c64 (u 32)) (ref sC1 si) (ref sC0 si)))
               (decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong y_str)) (call ulong (+ y_col (+ n0_base c64)))))
               (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) val) val)))))))))

;; ---------------------------------------------------------------------------
;; 3. K-Major Non-Transposed FP32 `0-ULP` Fused GLU MMA (`BM in {8, 16}`, `BN=32`)
;; ---------------------------------------------------------------------------

(.def (Q4kGpuTileGluOp. self [TileOpBase.])
  op-family: 'q4k-gpu-native-mma
  feature-name: 'q4k-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_k qname: "q4_k" pso-prefix: "mg_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 16 bn: 32 bk: 64 bank-pad: 4 warps: 8 min-batch: 9 max-batch: 16
  operand-a-reuse: 2
  pso-name: (string-append "mg_glu_q4kgpu_m" (number->string (.@ self bm)))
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
          (local-array half sA  (* BM +q4gpu-sa-stride+))
          (local-array half sBg (* 64 +q4gpu-sb-stride+))
          (local-array half sBu (* 64 +q4gpu-sb-stride+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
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
          (decl (gptr-ro uchar) tptr (+ w_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1280))))
          (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
          (decl half2 h1024 (call half2 (f16-lit 1024.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (decl half4 hm_cur (ref (cast-ro half4 (+ tptr (ul 1152))) hs4_idx))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (< a_r (u ,BM))
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                    (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (emit-q4k-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'hm_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1280))))
               (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))
               (set! hm_cur (ref (cast-ro half4 (+ tnx (ul 1152))) hs4_idx))))
            (decl (lptr-rw half) sb_my (?: (!= is_u_sg (u 0)) sBu sBg))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)  (mma-load mb sb_my +q4gpu-sb-stride+ sg_n kk #f)
              (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f)
                (mma-mulacc c1 ma1 mb)))
            (barrier))
          (decl (lptr-rw float) sCg (lcast float sBg))
          (decl (lptr-rw float) sCu (lcast float sBu))
          (if (== is_u_sg (u 0))
            ((mma-store c0 sCg 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sCg 32 sg_n (u 8))))
            ((mma-store c0 sCu 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sCu 32 sg_n (u 8)))))
          (barrier)
          (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
            (decl uint r (shr i (int 5)))
            (decl uint c (bit-and i (u 31)))
            (if (< (+ n0 c) N)
              ((set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                     (* (call mg_act (ref sCg i) act_kind) (ref sCu i))))))))))

;; ---------------------------------------------------------------------------
;; 4. Single-Dispatch 3-Way / 2-Way `BN=64` Multi-Projection (`Q+K+V`)
;; ---------------------------------------------------------------------------

(.def (Q4kGpuTileMultiProjOp. self [TileOpBase.])
  op-family: 'q4k-gpu-native-mma
  feature-name: 'q4k-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-multi3-proj-mma
  op-kind: 'linear staged-weights: 3 dtype-sym: 'q4_k qname: "q4_k" pso-prefix: "mg_qmm_multi3"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 3 max-batch: 64
  operand-a-reuse: 8
  pso-name: (string-append "mg_qmm_q4kgpu_multi3_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W0_gpu 0) (ro uchar W1_gpu 1) (ro uchar W2_gpu 2)
           (ro float X 3)
           (rw float Y0 4) (rw float Y1 5) (rw float Y2 6)
           (const uint N0 7) (const uint N1 8) (const uint N2 9)
           (const uint K 10) (const uint B 11))
          (decl uint gx  (gid-x))
          (decl uint gx0 (shr (+ N0 (u 63)) (int 6)))
          (decl uint gx1 (shr (+ N1 (u 63)) (int 6)))
          (decl uint gx2 (?: (> N2 (u 0)) (shr (+ N2 (u 63)) (int 6)) (u 0)))
          (decl uint b0  (* (gid-y) (u ,BM)))
          (if (or (>= gx (+ (+ gx0 gx1) gx2)) (>= b0 B)) ((return)))
          (decl uint m_idx (?: (< gx gx0) (u 0) (?: (< gx (+ gx0 gx1)) (u 1) (u 2))))
          (decl uint lgx   (?: (== m_idx (u 0)) gx (?: (== m_idx (u 1)) (- gx gx0) (- gx (+ gx0 gx1)))))
          (decl uint N_cur (?: (== m_idx (u 0)) N0 (?: (== m_idx (u 1)) N1 N2)))
          (decl uint n0_base (shl lgx (int 6)))
          (if (>= n0_base N_cur) ((return)))
          (decl uint bm   (call min (u ,BM) (- B b0)))
          (decl uint nt32 (shr (+ N_cur (u 31)) (int 5)))
          (decl uint nk64 (shr K (int 6)))
          (local-array half sA  (* BM +q4gpu-sa-stride+))
          (local-array half sB0 (* 64 +q4gpu-sb-stride+))
          (local-array half sB1 (* 64 +q4gpu-sb-stride+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint is_n1_sg (shr sg (int 2)))
          (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
          (decl uint is_n1 (shr tid (int 7)))
          (decl uint ltid  (bit-and tid (u 127)))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl uint nc4 (bit-and ltid (u 7)))
          (decl uint kg  (shr ltid (int 3)))
          (decl uint tn_safe (call min (+ (shl lgx (int 1)) is_n1) (- nt32 (u 1))))
          (decl (lptr-rw half) sb_dst (+ (?: (!= is_n1 (u 0)) sB1 sB0)
                                         (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
          (decl (gptr-ro uchar) W_cur (?: (== m_idx (u 0)) W0_gpu (?: (== m_idx (u 1)) W1_gpu W2_gpu)))
          (decl (gptr-rw float) Y_cur (?: (== m_idx (u 0)) Y0 (?: (== m_idx (u 1)) Y1 Y2)))
          (decl (gptr-ro uchar) tptr (+ W_cur (* (* (call ulong tn_safe) (call ulong nk64)) (ul 1280))))
          (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
          (decl half2 h1024 (call half2 (f16-lit 1024.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (decl half4 hm_cur (ref (cast-ro half4 (+ tptr (ul 1152))) hs4_idx))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (< a_r (u ,BM))
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                    (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (emit-q4k-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'hm_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1280))))
               (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))
               (set! hm_cur (ref (cast-ro half4 (+ tnx (ul 1152))) hs4_idx))))
            (decl (lptr-rw half) sb_my (?: (!= is_n1_sg (u 0)) sB1 sB0))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)  (mma-load mb sb_my +q4gpu-sb-stride+ sg_n kk #f)
              (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f)
                (mma-mulacc c1 ma1 mb)))
            (barrier))
          (decl (lptr-rw float) sC0 (lcast float sB0))
          (decl (lptr-rw float) sC1 (lcast float sB1))
          (if (== is_n1_sg (u 0))
            ((mma-store c0 sC0 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sC0 32 sg_n (u 8))))
            ((mma-store c0 sC1 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sC1 32 sg_n (u 8)))))
          (barrier)
          (for (decl uint i tid) (< i (* bm (u 64))) (+= i (u 256))
            (decl uint r   (shr i (int 6)))
            (decl uint c64 (bit-and i (u 63)))
            (if (< (+ n0_base c64) N_cur)
              ((decl uint c32 (bit-and c64 (u 31)))
               (decl uint si  (+ (shl r (int 5)) c32))
               (decl float val (?: (>= c64 (u 32)) (ref sC1 si) (ref sC0 si)))
               (decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N_cur)) (call ulong (+ n0_base c64))))
               (set! (ref Y_cur idx) val))))))))

;; ---------------------------------------------------------------------------
;; 5. Deterministic Split-K `BN=64` Linear MMA (`BM in {8, 16}`, `gy = S`)
;; ---------------------------------------------------------------------------

(.def (Q4kGpuSplitKLinearOp. self [TileOpBase.])
  op-family: 'q4k-gpu-native-mma
  feature-name: 'q4k-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-splitk-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_k qname: "q4_k" pso-prefix: "mg_qmm_sk"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 3 max-batch: 16
  operand-a-reuse: 2
  pso-name: (string-append "mg_qmm_q4kgpu_sk_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float P 2)
           (const uint N 3) (const uint K 4) (const uint B 5) (const uint S 6))
          (decl uint gx (gid-x))
          (decl uint s  (gid-y))
          (decl uint n0_base (shl gx (int 6)))
          (if (or (>= n0_base N) (>= s S) (== B (u 0))) ((return)))
          (decl uint bm (call min (u ,BM) B))
          (decl uint nt32 (shr (+ N (u 31)) (int 5)))
          (decl uint nk64 (shr K (int 6)))
          (decl uint kp_lo (/ (* s nk64) S))
          (decl uint kp_hi (/ (* (+ s (u 1)) nk64) S))
          (if (>= kp_lo kp_hi) ((return)))
          (local-array half sA  (* BM +q4gpu-sa-stride+))
          (local-array half sB0 (* 64 +q4gpu-sb-stride+))
          (local-array half sB1 (* 64 +q4gpu-sb-stride+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint is_n1_sg (shr sg (int 2)))
          (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
          (decl uint is_n1 (shr tid (int 7)))
          (decl uint ltid  (bit-and tid (u 127)))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl uint nc4 (bit-and ltid (u 7)))
          (decl uint kg  (shr ltid (int 3)))
          (decl uint tn_safe (call min (+ (shl gx (int 1)) is_n1) (- nt32 (u 1))))
          (decl (lptr-rw half) sb_dst (+ (?: (!= is_n1 (u 0)) sB1 sB0)
                                         (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn_safe) (call ulong nk64)) (ul 1280))))
          (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
          (decl half2 h1024 (call half2 (f16-lit 1024.0)))
          (decl (gptr-ro uchar) t0 (+ tptr (* (call ulong kp_lo) (ul 1280))))
          (decl uint2 v_cur  (ref (cast-ro uint2 t0) ltid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ t0 (ul 1024))) hs4_idx))
          (decl half4 hm_cur (ref (cast-ro half4 (+ t0 (ul 1152))) hs4_idx))
          (for (decl uint kp kp_lo) (< kp kp_hi) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (< a_r (u ,BM))
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                    (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong a_r) (call ulong K))) (+ k0 a_c))))))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (emit-q4k-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'hm_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 kp_hi)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1280))))
               (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))
               (set! hm_cur (ref (cast-ro half4 (+ tnx (ul 1152))) hs4_idx))))
            (decl (lptr-rw half) sb_my (?: (!= is_n1_sg (u 0)) sB1 sB0))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)  (mma-load mb sb_my +q4gpu-sb-stride+ sg_n kk #f)
              (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f)
                (mma-mulacc c1 ma1 mb)))
            (barrier))
          (decl (lptr-rw float) sC0 (lcast float sB0))
          (decl (lptr-rw float) sC1 (lcast float sB1))
          (if (== is_n1_sg (u 0))
            ((mma-store c0 sC0 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sC0 32 sg_n (u 8))))
            ((mma-store c0 sC1 32 sg_n (u 0))
             (when-compile m16? (mma-store c1 sC1 32 sg_n (u 8)))))
          (barrier)
          (decl ulong p_base (* (* (call ulong s) (call ulong B)) (call ulong N)))
          (for (decl uint i tid) (< i (* bm (u 64))) (+= i (u 256))
            (decl uint r   (shr i (int 6)))
            (decl uint c64 (bit-and i (u 63)))
            (if (< (+ n0_base c64) N)
              ((decl uint c32 (bit-and c64 (u 31)))
               (decl uint si  (+ (shl r (int 5)) c32))
               (decl float val (?: (>= c64 (u 32)) (ref sC1 si) (ref sC0 si)))
               (set! (ref P (+ p_base (+ (* (call ulong r) (call ulong N)) (call ulong (+ n0_base c64))))) val))))))))

(def +q4k-gpu-op-catalog+
  (list
    Q4kGpuTilePackOp.
    (.cc Q4kGpuTileLinearOp. bm: 8  bn: 64 warps: 8 min-batch: 3 max-batch: 8)
    (.cc Q4kGpuTileLinearOp. bm: 16 bn: 64 warps: 8 min-batch: 9 max-batch: 16)
    (.cc Q4kGpuTileGluOp. bm: 8  bn: 32 warps: 8 min-batch: 3 max-batch: 8)
    (.cc Q4kGpuTileGluOp. bm: 16 bn: 32 warps: 8 min-batch: 9 max-batch: 16)
    (.cc Q4kGpuTileMultiProjOp. bm: 8  bn: 64 warps: 8 min-batch: 3 max-batch: 8)
    (.cc Q4kGpuTileMultiProjOp. bm: 16 bn: 64 warps: 8 min-batch: 9 max-batch: 16)
    (.cc Q4kGpuSplitKLinearOp. bm: 8  bn: 64 warps: 8 min-batch: 3 max-batch: 8)
    (.cc Q4kGpuSplitKLinearOp. bm: 16 bn: 64 warps: 8 min-batch: 9 max-batch: 16)))

(def (emit-q4k-gpu-tiles-ast (lowering MetalTileLowering.))
  (map (lambda (op) (.call op .emit-ast lowering)) +q4k-gpu-op-catalog+))
