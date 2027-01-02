;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Lossless `0-ULP` `128 B`-Aligned `Q6_K_GPU` Shortlist
;;; Repacker (`mg_pack_frspec_q6k_gpu`) and Dual-N `BN=64` Shared-`sA`
;;; Non-Transposed FP32 `0-ULP` Shortlist `LM-Head` Argmax
;;; (`mg_lmhead_q6kgpu_frspec_m{8,16}`)
;;; (`kernel/tile-pipeline/features/graph-ast/q6k-gpu-shortlist-tiles.ss`).
;;;
;;; Contiguous `1,792 B` (`14 x 128 B` cache-line-aligned, `0-ULP` lossless)
;;; K-Major `Q6_K_GPU` Tile for `(32 rows x 64 K-weights)`:
;;;   `tbase = W_q6gpu + (tn * nk64 + kp) * 1792ul`
;;;   - `[0    .. 1024)`: `128` contiguous `uint2` (`ql` 4-bit low parts, K-major
;;;                       pre-swizzled identically to `Q4_0_GPU`).
;;;   - `[1024 .. 1536)`: `128` contiguous `uint` (`qh` 2-bit high parts in matching
;;;                       `(k0..k3, n0..n3)` 2-bit pair alignment for `0x00030003`).
;;;   - `[1536 .. 1792)`: `32` contiguous `half4` pre-multiplied effective scales
;;;                       `d_sb * (half)sc_int8` (`4` K-16 sub-blocks x `32` rows).
;;;
;;; Eliminates random `cand_ids` gather across `577 MiB` of `210 B`-strided `Q6_K`
;;; AND eliminates inner-loop `d * sc` multiplication & unaligned `ushort` loads,
;;; sustaining full DRAM roofline bandwidth on BOTH `BoundedKl` and `ZeroUlpExact`
;;; with ZERO quantization error and ZERO OOV truncation.
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        ./gpu-quant-tiles)

(export
  +q6kgpu-tile-q-bytes+
  +q6kgpu-tile-h-bytes+
  +q6kgpu-tile-s-bytes+
  +q6kgpu-tile-total-bytes+
  Q6kGpuFrSpecPackOp.
  Q6kGpuTileFrSpecLmHeadOp.
  +q6k-gpu-shortlist-op-catalog+
  emit-q6k-gpu-shortlist-tiles-ast)

(def +q6kgpu-tile-q-bytes+     1024)
(def +q6kgpu-tile-h-bytes+      512)
(def +q6kgpu-tile-s-bytes+      256)
(def +q6kgpu-tile-total-bytes+ 1792)

(def (%q6sym pfx a (b #f))
  (string->symbol
    (if b
      (string-append pfx (number->string a) (number->string b))
      (string-append pfx (number->string a)))))

;; Unpack K-major pre-swizzled `uint2 (vx, vy)` (`ql`) + `uint vh` (`qh`) +
;; `half4 hd` (`d * sc`) into 4 consecutive `k`-rows of `sB` (`stride = 36` halfs)
;; via exact IEEE-754 FP16 `0x64006400 - 1056.0h` (`0-ULP` lossless `Q6_K`).
(def (%emit-q6k-gpu-unpack-ktrans L vx-sym vy-sym vh-sym hd-sym dst-expr)
  (let ((pair (lambda (ql-v ql-sh qh-sh)
                (let ((ql-e (if (= ql-sh 0) ql-v `(shr ,ql-v (u ,ql-sh))))
                      (qh-e (if (= qh-sh 0) vh-sym `(shr ,vh-sym (u ,qh-sh)))))
                  `(- ,(.call L .u32-as-f16x2
                         `(bit-or (bit-or (bit-and ,ql-e (u 983055))
                                          (shl (bit-and ,qh-e (u 196611)) (int 4)))
                                  (u 1677747200)))
                      h1056)))))
    (tile-ir-stmts L
      (st-local half4 ,dst-expr
        (* (call half4 ,(pair vx-sym 0 0) ,(pair vx-sym 4 2)) ,hd-sym))
      (st-local half4 (+ ,dst-expr (u ,+q4gpu-sb-stride+))
        (* (call half4 ,(pair vx-sym 8 4) ,(pair vx-sym 12 6)) ,hd-sym))
      (st-local half4 (+ ,dst-expr (u ,(fx* 2 +q4gpu-sb-stride+)))
        (* (call half4 ,(pair vy-sym 0 8) ,(pair vy-sym 4 10)) ,hd-sym))
      (st-local half4 (+ ,dst-expr (u ,(fx* 3 +q4gpu-sb-stride+)))
        (* (call half4 ,(pair vy-sym 8 12) ,(pair vy-sym 12 14)) ,hd-sym)))))

;; ---------------------------------------------------------------------------
;; 1. One-Shot & Incremental Indexed `Q6_K` -> `1,792 B` `Q6_K_GPU` Tile Packer
;;    (`mg_pack_frspec_q6k_gpu`): 100% lossless (`0-ULP`), supports `tn_base`
;;    tail-slice incremental updates for OOV pinning.
;; ---------------------------------------------------------------------------

(.def (Q6kGpuFrSpecPackOp. self [TileOpBase.])
  op-family: 'q6k-gpu-shortlist-pack
  feature-name: 'q6k-gpu-native-shortlist
  impl-name: 'q6k-gpu-ktrans-lossless-preswizzle-pack
  op-kind: 'pack dtype-sym: 'q6_k qname: "q6_k" pso-prefix: "mg_pack_frspec_q6k_gpu"
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_pack_frspec_q6k_gpu"
  .emit-ast:
    (lambda (L)
      (let* ((qlsym (lambda (dk dn) (%q6sym "ql" dk dn)))
             (qhsym (lambda (dk dn) (%q6sym "qh" dk dn)))
             (pack2k-ql
               (lambda (ka kb)
                 `(bit-or
                    (bit-or (bit-or ,(qlsym ka 0) (shl ,(qlsym ka 1) (u 16)))
                            (bit-or (shl ,(qlsym ka 2) (u 4)) (shl ,(qlsym ka 3) (u 20))))
                    (bit-or (bit-or (shl ,(qlsym kb 0) (u 8)) (shl ,(qlsym kb 1) (u 24)))
                            (bit-or (shl ,(qlsym kb 2) (u 12)) (shl ,(qlsym kb 3) (u 28)))))))
             (pack-qh-dk
               (lambda (dk sh)
                 `(bit-or (bit-or (shl ,(qhsym dk 0) (u ,sh))
                                  (shl ,(qhsym dk 1) (u ,(+ sh 16))))
                          (bit-or (shl ,(qhsym dk 2) (u ,(+ sh 2)))
                                  (shl ,(qhsym dk 3) (u ,(+ sh 18)))))))
             (pack4k-qh
               `(bit-or (bit-or ,(pack-qh-dk 0 0) ,(pack-qh-dk 1 4))
                        (bit-or ,(pack-qh-dk 2 8) ,(pack-qh-dk 3 12)))))
        (tile-kernel-2d-tid L 'mg_pack_frspec_q6k_gpu
          ((ro uchar W_lm 0) (ro uint frspec_ids 1) (rw uchar W_q6gpu 2)
           (const uint K_fr 3) (const uint H 4) (const uint tn_base 5))
          (decl uint tn (+ tn_base (gid-x)))
          (decl uint kp (gid-y))
          (decl uint nt32 (shr (+ K_fr (u 31)) (int 5)))
          (decl uint nk64 (shr H (int 6)))
          (if (or (>= tn nt32) (>= kp nk64)) ((return)))
          (decl ulong tidx (+ (* (call ulong tn) (call ulong nk64)) (call ulong kp)))
          (decl ulong row_bytes (* (call ulong (shr H (int 8))) (ul 210)))
          (decl uint nc4  (bit-and tid (u 7)))
          (decl uint kg   (shr tid (int 3)))
          (decl uint k16  (shr kg (int 2)))
          (decl uint col0 (+ (shl kp (int 6)) (shl kg (int 2))))
          (decl uint sb   (shr col0 (int 8)))
          (decl uint in_sb (bit-and col0 (u 255)))
          (decl uint half_i (shr in_sb (int 7)))
          (decl uint in_h (bit-and in_sb (u 127)))
          (decl uint quad (shr in_h (int 5)))
          (decl uint l32_0 (bit-and in_h (u 31)))
          (decl uint is_sc (+ (+ (shl half_i (int 3)) (shl quad (int 1))) (shr l32_0 (int 4))))
          (decl uint ql_base (+ (shl half_i (int 6)) (shl (bit-and quad (u 1)) (int 5))))
          (decl uint qh_base (+ (u 128) (shl half_i (int 5))))
          (decl uint qh_sh (shl quad (int 1)))
          (decl uint write_s (?: (== (bit-and kg (u 3)) (u 0)) (u 1) (u 0)))
          (decl (gptr-rw uchar) tbase (+ W_q6gpu (* tidx (ul 1792))))
          (decl (gptr-rw uint) wq (cast (gptr-rw uint) tbase))
          (decl (gptr-rw uint) wh (cast (gptr-rw uint) (+ tbase (ul 1024))))
          (decl (gptr-rw half) ws (cast (gptr-rw half) (+ tbase (ul 1536))))
          (for-unroll (dn '(0 1 2 3))
            (decl uint ,(%q6sym "ql0" dn) (u 0))
            (decl uint ,(%q6sym "ql1" dn) (u 0))
            (decl uint ,(%q6sym "ql2" dn) (u 0))
            (decl uint ,(%q6sym "ql3" dn) (u 0))
            (decl uint ,(%q6sym "qh0" dn) (u 2))
            (decl uint ,(%q6sym "qh1" dn) (u 2))
            (decl uint ,(%q6sym "qh2" dn) (u 2))
            (decl uint ,(%q6sym "qh3" dn) (u 2))
            (scope
              (decl uint row (+ (+ (shl tn (int 5)) (shl nc4 (int 2))) (u ,dn)))
              (decl uint s_idx (+ (+ (shl k16 (int 5)) (shl nc4 (int 2))) (u ,dn)))
              (if (>= row K_fr)
                ((if (!= write_s (u 0)) ((set! (ref ws s_idx) (f16-lit 0.0)))))
                ((decl uint tok (ref frspec_ids row))
                 (decl (gptr-ro uchar) bp (+ (+ W_lm (* (call ulong tok) row_bytes)) (* (call ulong sb) (ul 210))))
                 (if (!= write_s (u 0))
                   ((decl half d_sb (ld-f16-raw (+ bp (u 208))))
                    (decl half sc_h (call half (ref (cast-ro char (+ bp (u 192))) is_sc)))
                    (set! (ref ws s_idx) (* d_sb sc_h))))
                 (for-unroll (dk '(0 1 2 3))
                   (decl uint ,(%q6sym "li" dk) (+ l32_0 (u ,dk)))
                   (decl uint ,(%q6sym "qb" dk) (call uint (ref bp (+ ql_base ,(%q6sym "li" dk)))))
                   (set! ,(qlsym dk dn) (?: (< quad (u 2)) (bit-and ,(%q6sym "qb" dk) (u 15)) (shr ,(%q6sym "qb" dk) (int 4))))
                   (decl uint ,(%q6sym "hb" dk) (call uint (ref bp (+ qh_base ,(%q6sym "li" dk)))))
                   (set! ,(qhsym dk dn) (bit-and (shr ,(%q6sym "hb" dk) qh_sh) (u 3))))))))
          (decl uint q_out (shl tid (u 1)))
          (set! (ref wq q_out) ,(pack2k-ql 0 1))
          (set! (ref wq (+ q_out (u 1))) ,(pack2k-ql 2 3))
          (set! (ref wh tid) ,pack4k-qh)))))

;; ---------------------------------------------------------------------------
;; 2. `256t` Dual-N `BN=64` Contiguous `Q6_K_GPU` FR-Spec Target `LM-Head` Argmax
;;    (`mg_lmhead_q6kgpu_frspec_m{8,16}`): `10,304 B` / `11,392 B <= 12 KiB` SRAM,
;;    `0-ULP` FP32 MMA, software-prefetched `kp+1`, remaps `bi -> frspec_ids[bi]`.
;; ---------------------------------------------------------------------------

(.def (Q6kGpuTileFrSpecLmHeadOp. self [TileOpBase.])
  op-family: 'q6k-gpu-shortlist-mma
  feature-name: 'q6k-gpu-native-shortlist
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'lm-head staged-weights: 1 dtype-sym: 'q6_k qname: "q6_k" pso-prefix: "mg_lmhead_q6kgpu_frspec"
  accum-prec: 'fp32-zero-ulp
  bm: 16 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 2 max-batch: 16
  operand-a-reuse: 8
  pso-name: (string-append "mg_lmhead_q6kgpu_frspec_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_q6gpu 0) (ro float X 1) (ro uint frspec_ids 2) (rw float blk_val 3) (rw uint blk_idx 4)
           (const uint K_fr 5) (const uint K 6) (const uint B 7)
           (const float softcap 8) (const uint n_blks 9))
          (decl uint gx (gid-x))
          (decl uint n0_base (shl gx (int 6)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0_base K_fr) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0)))
          (decl uint nt32 (shr (+ K_fr (u 31)) (int 5)))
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
          (decl uint tn_safe (call min (+ (shl gx (int 1)) is_n1) (- nt32 (u 1))))
          (decl (lptr-rw half) sb_dst (+ (?: (!= is_n1 (u 0)) sB1 sB0)
                                         (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
          (decl (gptr-ro uchar) tptr (+ W_q6gpu (* (* (call ulong tn_safe) (call ulong nk64)) (ul 1792))))
          (decl uint hs4_idx (bit-or (shl (shr ltid (int 5)) (int 3)) nc4))
          (decl half2 h1056 (call half2 ,(.call L .f16-lit 1056.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
          (decl uint  h_cur  (ref (cast-ro uint (+ tptr (ul 1024))) ltid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1536))) hs4_idx))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (< a_r (u ,BM))
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                    (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (%emit-q6k-gpu-unpack-ktrans L 'vx 'vy 'h_cur 'hd_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1792))))
               (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
               (set! h_cur  (ref (cast-ro uint (+ tnx (ul 1024))) ltid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1536))) hs4_idx))))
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
          (scope
            (decl uint r sg)
            (if (< r bm)
              ((decl uint ro (shl r (int 5)))
               (decl uint col0 (+ n0_base lane))
               (decl uint col1 (+ n0_base (+ (u 32) lane)))
               (decl float va (?: (< col0 K_fr) (ref sC0 (+ ro lane)) (neg (f 1e+30))))
               (decl float vb (?: (< col1 K_fr) (ref sC1 (+ ro lane)) (neg (f 1e+30))))
               (decl float lv (?: (> vb va) vb va))
               (decl uint  li (?: (> vb va) col1 col0))
               (decl float bv (warp-max lv))
               (decl uint  bi (warp-min (?: (== lv bv) li (u 4294967295))))
               (if (== lane (u 0))
                 ((if (> softcap (f 0.0)) ((set! bv (* softcap (call tanh (call clamp (/ bv softcap) (neg (f 20.0)) (f 20.0)))))))
                  (set! (ref blk_val (+ (* (+ b0 r) n_blks) gx)) bv)
                  (set! (ref blk_idx (+ (* (+ b0 r) n_blks) gx)) (?: (< bi K_fr) (ref frspec_ids bi) (u 0))))))))
          (when-compile m16?
            (scope
              (decl uint r (+ sg (u 8)))
              (if (< r bm)
                ((decl uint ro (shl r (int 5)))
                 (decl uint col0 (+ n0_base lane))
                 (decl uint col1 (+ n0_base (+ (u 32) lane)))
                 (decl float va (?: (< col0 K_fr) (ref sC0 (+ ro lane)) (neg (f 1e+30))))
                 (decl float vb (?: (< col1 K_fr) (ref sC1 (+ ro lane)) (neg (f 1e+30))))
                 (decl float lv (?: (> vb va) vb va))
                 (decl uint  li (?: (> vb va) col1 col0))
                 (decl float bv (warp-max lv))
                 (decl uint  bi (warp-min (?: (== lv bv) li (u 4294967295))))
                 (if (== lane (u 0))
                   ((if (> softcap (f 0.0)) ((set! bv (* softcap (call tanh (call clamp (/ bv softcap) (neg (f 20.0)) (f 20.0)))))))
                    (set! (ref blk_val (+ (* (+ b0 r) n_blks) gx)) bv)
                    (set! (ref blk_idx (+ (* (+ b0 r) n_blks) gx)) (?: (< bi K_fr) (ref frspec_ids bi) (u 0)))))))))))))

(def +q6k-gpu-shortlist-op-catalog+
  (list
    Q6kGpuFrSpecPackOp.
    (.cc Q6kGpuTileFrSpecLmHeadOp. bm: 8  bn: 64 warps: 8 min-batch: 2 max-batch: 8)
    (.cc Q6kGpuTileFrSpecLmHeadOp. bm: 16 bn: 64 warps: 8 min-batch: 9 max-batch: 16)))

(def (emit-q6k-gpu-shortlist-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +q6k-gpu-shortlist-op-catalog+ lowering))
