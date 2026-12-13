;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; RFC-0005 Dim IV-B (`01.05`): Ordered-Spine `0-ULP` Fused `RMSNorm + Q4_0_GPU`
;;; (Zero-Barrier Register Tiles `BM in {1, 2, 4}`, Non-Transposed FP32 MMA
;;; `BM in {8, 16}`, and Fused `RMSNorm + F32 Dual-Concat`)
;;; (`kernel/tile-pipeline/features/graph-ast/ordered-spine-fused-quant-tiles.ss`).
;;;
;;; Bit-Exact `0-ULP` Prologue Invariant:
;;;   Every fused prologue replicates 256-thread `mg_rmsnorm_b` `float4` FMA
;;;   accumulation and 8-warp SIMD reduction order identically (2-pass `tid` /
;;;   `tid+128` on 128-thread TGs, direct 1-pass on 256-thread TGs), guaranteeing
;;;   bit-identical `rsqrt(tot / float(K) + eps)` and `(x4 * inv) * wn4` with ZERO
;;;   intermediate FP32 DRAM writes/reads and ZERO K-reduction spine reordering!
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats
        "./gpu-native-quant-tiles.ss")

(export
  FusedRmsNormQ4RegLinearOp.
  FusedRmsNormQ4TileLinearOp.
  FusedRmsNormQ4RegGluOp.
  FusedRmsNormQ4TileGluOp.
  FusedRmsNormF32DualConcatOp.
  +ordered-spine-fused-quant-catalog+
  emit-ordered-spine-fused-quant-tiles-ast)

(def +osfq-sa-stride+ 68)
(def +osfq-sb-stride+ 36)

(def (%emit-osfq-unpack-sram L vx-sym vy-sym hd-sym dst-expr)
  (let ((pair (lambda (v sh)
                (let ((shifted (if (= sh 0) v `(shr ,v (u ,sh)))))
                  `(- ,(.call L .u32-as-f16x2
                         `(bit-or (bit-and ,shifted (u 983055))
                                  (u 1677747200)))
                      h1032)))))
    (tile-ir-stmts L
      (st-local half4 ,dst-expr
        (* (call half4 ,(pair vx-sym 0) ,(pair vx-sym 4)) ,hd-sym))
      (st-local half4 (+ ,dst-expr (u ,+osfq-sb-stride+))
        (* (call half4 ,(pair vx-sym 8) ,(pair vx-sym 12)) ,hd-sym))
      (st-local half4 (+ ,dst-expr (u ,(fx* 2 +osfq-sb-stride+)))
        (* (call half4 ,(pair vy-sym 0) ,(pair vy-sym 4)) ,hd-sym))
      (st-local half4 (+ ,dst-expr (u ,(fx* 3 +osfq-sb-stride+)))
        (* (call half4 ,(pair vy-sym 8) ,(pair vy-sym 12)) ,hd-sym)))))

(def (%emit-osfq-unpack-reg4 L vx-sym vy-sym hd-sym pfx)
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

;; Bit-exact 256-thread-equivalent `mg_rmsnorm_b` prologue computing `sInv[0..bm-1]`
;; using `sSh[bm * 8]` (`<= 128` floats) and 2 total barriers across all rows!
(def (%emit-rmsnorm-prologue-128 L BM sh-sym inv-sym)
  (let ((ms (%iota BM)))
    (tile-ir-stmts L
      (decl uint n4 (shr K (int 2)))
      (for-unroll (m ms)
        (if (< (u ,m) bm)
          ((decl (gptr-ro float4) x4 (cast-ro float4 (+ X (* (call ulong (+ b0 (u ,m))) (call ulong K)))))
           (decl float4 s4a (call float4 (f 0.0)))
           (decl float4 s4b (call float4 (f 0.0)))
           (for (decl uint i tid) (< i n4) (+= i (u 256))
             (decl float4 va (ref x4 i))
             (set! s4a (fma va va s4a)))
           (for (decl uint i (+ tid (u 128))) (< i n4) (+= i (u 256))
             (decl float4 vb (ref x4 i))
             (set! s4b (fma vb vb s4b)))
           (decl float sa (warp-sum (+ (+ (field s4a x) (field s4a y)) (+ (field s4a z) (field s4a w)))))
           (decl float sb (warp-sum (+ (+ (field s4b x) (field s4b y)) (+ (field s4b z) (field s4b w)))))
           (if (== lane (u 0))
             ((set! (ref ,sh-sym (+ (u ,(fx* m 8)) sg)) sa)
              (set! (ref ,sh-sym (+ (u ,(fx+ (fx* m 8) 4)) sg)) sb))))))
      (barrier)
      (if (< tid (u 32))
        ((for-unroll (m ms)
           (if (< (u ,m) bm)
             ((decl float wv (?: (< tid (u 8)) (ref ,sh-sym (+ (u ,(fx* m 8)) tid)) (f 0.0)))
              (decl float tot (warp-sum wv))
              (if (== tid (u 0))
                ((set! (ref ,inv-sym (u ,m)) (call rsqrt (+ (/ tot (call float K)) eps))))))))))
      (barrier))))

(def (%emit-rmsnorm-prologue-256 L BM sh-sym inv-sym)
  (let ((ms (%iota BM)))
    (tile-ir-stmts L
      (decl uint n4 (shr K (int 2)))
      (for-unroll (m ms)
        (if (< (u ,m) bm)
          ((decl (gptr-ro float4) x4 (cast-ro float4 (+ X (* (call ulong (+ b0 (u ,m))) (call ulong K)))))
           (decl float4 s4 (call float4 (f 0.0)))
           (for (decl uint i tid) (< i n4) (+= i (u 256))
             (decl float4 v (ref x4 i))
             (set! s4 (fma v v s4)))
           (decl float ss (warp-sum (+ (+ (field s4 x) (field s4 y)) (+ (field s4 z) (field s4 w)))))
           (if (== lane (u 0)) ((set! (ref ,sh-sym (+ (u ,(fx* m 8)) sg)) ss))))))
      (barrier)
      (if (< tid (u 32))
        ((for-unroll (m ms)
           (if (< (u ,m) bm)
             ((decl float wv (?: (< tid (u 8)) (ref ,sh-sym (+ (u ,(fx* m 8)) tid)) (f 0.0)))
              (decl float tot (warp-sum wv))
              (if (== tid (u 0))
                ((set! (ref ,inv-sym (u ,m)) (call rsqrt (+ (/ tot (call float K)) eps))))))))))
      (barrier))))

;; ---------------------------------------------------------------------------
;; 1. Fused `RMSNorm + Q4_0_GPU` Zero-Barrier Register Linear (`BM in {1, 2, 4}`)
;; ---------------------------------------------------------------------------

(.def (FusedRmsNormQ4RegLinearOp. self [TileOpBase.])
  op-family: 'ordered-spine-fused-rmsnorm-reg
  feature-name: 'ordered-spine-fused-rmsnorm-q4gpu
  tile-family: 'coalesced-ktrans-reg-tile
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_rmsnorm_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 4
  sram-bytes: 2048 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_rmsnorm_qmm_q4reg_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm)) (ms (%iota BM)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (ro float W_norm 2) (rw float Y 3)
           (const uint N 4) (const uint K 5) (const uint B 6)
           (const uint y_ctrl 7) (const uint y_stride 8) (const float eps 9))
          (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0))) (decl uint nk64 (shr K (int 6)))
          (decl uint add_y (bit-and y_ctrl (u 1))) (decl uint y_col (shr y_ctrl (int 1)))
          (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
          (local-array float sRed 512)
          (local-array float sInv 8)
          (splice (%emit-rmsnorm-prologue-128 L BM 'sRed 'sInv))
          (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl (gptr-ro float) wnp (+ W_norm (shl kg (int 2))))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for-unroll (m ms)
            (decl float4 ,(%sym "a" m) (call float4 (f 0.0)))
            (decl float  ,(%sym "inv" m) (ref sInv (u ,m)))
            (decl (gptr-ro float) ,(%sym "xp" m) (+ (+ X (* (call ulong (+ b0 (call min (u ,m) (- bm (u 1))))) (call ulong K))) (shl kg (int 2)))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
            (decl half4 hd hd_cur)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) tid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
            (splice (%emit-osfq-unpack-reg4 L 'vx 'vy 'hd "w"))
            (decl uint k0 (shl kp (int 6)))
            (decl float4 wn (ld-ro float4 (+ wnp k0)))
            (for-unroll (m ms)
              (if (< (u ,m) bm)
                ((decl float4 xv (* (* (ld-ro float4 (+ ,(%sym "xp" m) k0)) ,(%sym "inv" m)) wn))
                 (+= ,(%sym "a" m) (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                                      (+ (* w2 (field xv z)) (* w3 (field xv w)))))))))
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

;; ---------------------------------------------------------------------------
;; 2. Fused `RMSNorm + Q4_0_GPU` Non-Transposed FP32 MMA Linear (`BM in {8, 16}`)
;; ---------------------------------------------------------------------------

(.def (FusedRmsNormQ4TileLinearOp. self [TileOpBase.])
  op-family: 'ordered-spine-fused-rmsnorm-mma
  feature-name: 'ordered-spine-fused-rmsnorm-q4gpu
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_rmsnorm_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 5 max-batch: 16
  operand-a-reuse: 4
  pso-name: (string-append "mg_rmsnorm_qmm_q4gpu_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm)) (m16? (fx= BM 16)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (ro float W_norm 2) (rw float Y 3)
           (const uint N 4) (const uint K 5) (const uint B 6)
           (const uint y_ctrl 7) (const uint y_stride 8) (const float eps 9))
          (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0))) (decl uint nk64 (shr K (int 6)))
          (decl uint add_y (bit-and y_ctrl (u 1))) (decl uint y_col (shr y_ctrl (int 1)))
          (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
          (local-array half sA (* BM +osfq-sa-stride+))
          (local-array half sB (* 64 +osfq-sb-stride+))
          (local-array float sInv 16)
          (decl (lptr-rw float) sSh (lcast float sB))
          (splice (%emit-rmsnorm-prologue-128 L BM 'sSh 'sInv))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint sg_n (* sg (u 8)))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl float inv_a0 (?: (< a_r bm) (ref sInv a_r) (f 0.0)))
          (when-compile m16? (decl float inv_a1 (?: (< (+ a_r (u 8)) bm) (ref sInv (+ a_r (u 8))) (f 0.0))))
          (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
          (decl (lptr-rw half) sb_dst (+ sB (+ (* (shl kg (int 2)) (u ,+osfq-sb-stride+)) (shl nc4 (int 2)))))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (decl float4 wn (?: (< (+ k0 a_c) K) (ld-ro float4 (+ W_norm (+ k0 a_c))) (call float4 (f 0.0))))
            (if (and (< a_r bm) (< (+ k0 a_c) K))
              ((st-local half4 (+ sA (+ (* a_r (u ,+osfq-sa-stride+)) a_c))
                 (f32x4->f16x4 (* (* (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))) inv_a0) wn))))
              ((st-local half4 (+ sA (+ (* a_r (u ,+osfq-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
            (when-compile m16?
              (if (and (< (+ a_r (u 8)) bm) (< (+ k0 a_c) K))
                ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+osfq-sa-stride+)) a_c))
                   (f32x4->f16x4 (* (* (ld-ro float4 (+ (+ X (* (call ulong (+ b0 (+ a_r (u 8)))) (call ulong K))) (+ k0 a_c))) inv_a1) wn))))
                ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+osfq-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
            (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
            (splice (%emit-osfq-unpack-sram L 'vx 'vy 'hd_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) tid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag mb)  (mma-load mb sB +osfq-sb-stride+ sg_n kk #f)
              (mma-frag ma0) (mma-load ma0 sA +osfq-sa-stride+ kk (u 0) #f)
              (mma-mulacc c0 ma0 mb)
              (when-compile m16?
                (mma-frag ma1) (mma-load ma1 sA +osfq-sa-stride+ kk (u 8) #f)
                (mma-mulacc c1 ma1 mb)))
            (barrier))
          (decl (lptr-rw float) sC (lcast float sB))
          (mma-store c0 sC 32 sg_n (u 0))
          (when-compile m16? (mma-store c1 sC 32 sg_n (u 8)))
          (barrier)
          (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
            (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
            (if (< (+ n0 c) N)
              ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong y_str)) (call ulong (+ y_col (+ n0 c)))))
               (decl float val (ref sC i))
               (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) val) val)))))))))

;; ---------------------------------------------------------------------------
;; 3. Fused `RMSNorm + Q4_0_GPU` Zero-Barrier Register GLU (`BM in {1, 2, 4}`)
;; ---------------------------------------------------------------------------

(.def (FusedRmsNormQ4RegGluOp. self [TileOpBase.])
  op-family: 'ordered-spine-fused-rmsnorm-reg
  feature-name: 'ordered-spine-fused-rmsnorm-q4gpu
  tile-family: 'coalesced-ktrans-reg-tile
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_rmsnorm_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 4
  sram-bytes: 4096 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_rmsnorm_glu_q4reg_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm)) (ms (%iota BM)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (ro float W_norm 3) (rw float Y 4)
           (const uint N 5) (const uint K 6) (const uint B 7) (const uint act_kind 8) (const float eps 9))
          (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0))) (decl uint nk64 (shr K (int 6)))
          (local-array float sRed 1024)
          (local-array float sInv 8)
          (splice (%emit-rmsnorm-prologue-128 L BM 'sRed 'sInv))
          (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl ulong boff (* (* (call ulong tn) (call ulong nk64)) (ul 1152)))
          (decl (gptr-ro uchar) tpg (+ Wg_gpu boff)) (decl (gptr-ro uchar) tpu (+ Wu_gpu boff))
          (decl (gptr-ro float) wnp (+ W_norm (shl kg (int 2))))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (for-unroll (m ms)
            (decl float4 ,(%sym "ag" m) (call float4 (f 0.0)))
            (decl float4 ,(%sym "au" m) (call float4 (f 0.0)))
            (decl float  ,(%sym "inv" m) (ref sInv (u ,m)))
            (decl (gptr-ro float) ,(%sym "xp" m) (+ (+ X (* (call ulong (+ b0 (call min (u ,m) (- bm (u 1))))) (call ulong K))) (shl kg (int 2)))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl ulong off (* (call ulong kp) (ul 1152)))
            (decl uint k0 (shl kp (int 6)))
            (decl float4 wn (ld-ro float4 (+ wnp k0)))
            (for-unroll (m ms)
              (decl float4 ,(%sym "xv" m)
                (?: (< (u ,m) bm)
                    (* (* (ld-ro float4 (+ ,(%sym "xp" m) k0)) ,(%sym "inv" m)) wn)
                    (call float4 (f 0.0)))))
            (scope
              (decl (gptr-ro uchar) tc (+ tpg off))
              (decl uint2 vc (ref (cast-ro uint2 tc) tid))
              (decl half4 hd (ref (cast-ro half4 (+ tc (ul 1024))) hs4_idx))
              (decl uint vx (field vc x)) (decl uint vy (field vc y))
              (splice (%emit-osfq-unpack-reg4 L 'vx 'vy 'hd "wg"))
              (for-unroll (m ms)
                (if (< (u ,m) bm)
                  ((+= ,(%sym "ag" m) (+ (+ (* wg0 (field ,(%sym "xv" m) x)) (* wg1 (field ,(%sym "xv" m) y)))
                                         (+ (* wg2 (field ,(%sym "xv" m) z)) (* wg3 (field ,(%sym "xv" m) w)))))))))
            (scope
              (decl (gptr-ro uchar) tc (+ tpu off))
              (decl uint2 vc (ref (cast-ro uint2 tc) tid))
              (decl half4 hd (ref (cast-ro half4 (+ tc (ul 1024))) hs4_idx))
              (decl uint vx (field vc x)) (decl uint vy (field vc y))
              (splice (%emit-osfq-unpack-reg4 L 'vx 'vy 'hd "wu"))
              (for-unroll (m ms)
                (if (< (u ,m) bm)
                  ((+= ,(%sym "au" m) (+ (+ (* wu0 (field ,(%sym "xv" m) x)) (* wu1 (field ,(%sym "xv" m) y)))
                                         (+ (* wu2 (field ,(%sym "xv" m) z)) (* wu3 (field ,(%sym "xv" m) w))))))))))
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

;; ---------------------------------------------------------------------------
;; 4. Fused `RMSNorm + Q4_0_GPU` FP32 MMA GLU (`BM in {8, 16}`)
;; ---------------------------------------------------------------------------

(.def (FusedRmsNormQ4TileGluOp. self [TileOpBase.])
  op-family: 'ordered-spine-fused-rmsnorm-mma
  feature-name: 'ordered-spine-fused-rmsnorm-q4gpu
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_rmsnorm_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 5 max-batch: 16
  operand-a-reuse: 2
  pso-name: (string-append "mg_rmsnorm_glu_q4gpu_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm)) (m16? (fx= BM 16)) (nm (string->symbol (.@ self pso-name))))
        (if m16?
          (tile-kernel-2d-tid L nm
            ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (ro float W_norm 3) (rw float Y 4)
             (const uint N 5) (const uint K 6) (const uint B 7) (const uint act_kind 8) (const float eps 9))
            (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u 16)))
            (if (or (>= n0 N) (>= b0 B)) ((return)))
            (decl uint bm (call min (u 16) (- B b0))) (decl uint nk64 (shr K (int 6)))
            (local-array half sA (* 16 +osfq-sa-stride+))
            (local-array half sBg (* 64 +osfq-sb-stride+))
            (local-array half sBu (* 64 +osfq-sb-stride+))
            (local-array float sInv 16)
            (decl (lptr-rw float) sSh (lcast float sBg))
            (splice (%emit-rmsnorm-prologue-256 L 16 'sSh 'sInv))
            (mma-acc-typed #f c0) (mma-acc-typed #f c1)
            (decl uint is_u_sg (shr sg (int 2))) (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
            (decl uint is_u_t (shr tid (int 7))) (decl uint ltid (bit-and tid (u 127)))
            (decl uint a_r (shr tid (int 4))) (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
            (decl float inv_a (?: (< a_r bm) (ref sInv a_r) (f 0.0)))
            (decl uint nc4 (bit-and ltid (u 7))) (decl uint kg (shr ltid (int 3)))
            (decl (lptr-rw half) sb_dst (+ (?: (!= is_u_t (u 0)) sBu sBg)
                                           (+ (* (shl kg (int 2)) (u ,+osfq-sb-stride+)) (shl nc4 (int 2)))))
            (decl (gptr-ro uchar) w_cur (?: (!= is_u_t (u 0)) Wu_gpu Wg_gpu))
            (decl (gptr-ro uchar) tptr (+ w_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
            (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
            (decl half2 h1032 (call half2 (f16-lit 1032.0)))
            (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
            (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
            (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
              (decl uint k0 (shl kp (int 6)))
              (if (and (< a_r bm) (< (+ k0 a_c) K))
                ((decl float4 wn (ld-ro float4 (+ W_norm (+ k0 a_c))))
                 (st-local half4 (+ sA (+ (* a_r (u ,+osfq-sa-stride+)) a_c))
                   (f32x4->f16x4 (* (* (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))) inv_a) wn))))
                ((st-local half4 (+ sA (+ (* a_r (u ,+osfq-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
              (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
              (splice (%emit-osfq-unpack-sram L 'vx 'vy 'hd_cur 'sb_dst))
              (barrier)
              (decl uint kp1 (+ kp (u 1)))
              (if (< kp1 nk64)
                ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
                 (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
                 (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
              (if (== is_u_sg (u 0))
                ((pragma-unroll)
                 (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                   (mma-frag mb)  (mma-load mb sBg +osfq-sb-stride+ sg_n kk #f)
                   (mma-frag ma0) (mma-load ma0 sA +osfq-sa-stride+ kk (u 0) #f)
                   (mma-mulacc c0 ma0 mb)
                   (mma-frag ma1) (mma-load ma1 sA +osfq-sa-stride+ kk (u 8) #f)
                   (mma-mulacc c1 ma1 mb)))
                ((pragma-unroll)
                 (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                   (mma-frag mb)  (mma-load mb sBu +osfq-sb-stride+ sg_n kk #f)
                   (mma-frag ma0) (mma-load ma0 sA +osfq-sa-stride+ kk (u 0) #f)
                   (mma-mulacc c0 ma0 mb)
                   (mma-frag ma1) (mma-load ma1 sA +osfq-sa-stride+ kk (u 8) #f)
                   (mma-mulacc c1 ma1 mb))))
              (barrier))
            (decl (lptr-rw float) sCg (lcast float sBg))
            (decl (lptr-rw float) sCu (lcast float sBu))
            (if (== is_u_sg (u 0))
              ((mma-store c0 sCg 32 sg_n (u 0)) (mma-store c1 sCg 32 sg_n (u 8)))
              ((mma-store c0 sCu 32 sg_n (u 0)) (mma-store c1 sCu 32 sg_n (u 8))))
            (barrier)
            (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
              (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
              (if (< (+ n0 c) N)
                ((set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                       (* (call mg_act (ref sCg i) act_kind) (ref sCu i)))))))
          (tile-kernel-2d-tid L nm
            ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (ro float W_norm 3) (rw float Y 4)
             (const uint N 5) (const uint K 6) (const uint B 7) (const uint act_kind 8) (const float eps 9))
            (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u 8)))
            (if (or (>= n0 N) (>= b0 B)) ((return)))
            (decl uint bm (call min (u 8) (- B b0))) (decl uint nk64 (shr K (int 6)))
            (local-array half sA (* 8 +osfq-sa-stride+))
            (local-array half sB (* 64 +osfq-sb-stride+))
            (local-array float sInv 8)
            (decl (lptr-rw float) sSh (lcast float sB))
            (splice (%emit-rmsnorm-prologue-128 L 8 'sSh 'sInv))
            (mma-acc-typed #f cg) (mma-acc-typed #f cu)
            (decl uint sg_n (* sg (u 8)))
            (decl uint a_r (shr tid (int 4))) (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
            (decl float inv_a (?: (< a_r bm) (ref sInv a_r) (f 0.0)))
            (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
            (decl (lptr-rw half) sb_dst (+ sB (+ (* (shl kg (int 2)) (u ,+osfq-sb-stride+)) (shl nc4 (int 2)))))
            (decl ulong base_off (* (* (call ulong tn) (call ulong nk64)) (ul 1152)))
            (decl (gptr-ro uchar) tpg (+ Wg_gpu base_off)) (decl (gptr-ro uchar) tpu (+ Wu_gpu base_off))
            (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
            (decl half2 h1032 (call half2 (f16-lit 1032.0)))
            (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
              (decl uint k0 (shl kp (int 6)))
              (if (and (< a_r bm) (< (+ k0 a_c) K))
                ((decl float4 wn (ld-ro float4 (+ W_norm (+ k0 a_c))))
                 (st-local half4 (+ sA (+ (* a_r (u ,+osfq-sa-stride+)) a_c))
                   (f32x4->f16x4 (* (* (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))) inv_a) wn))))
                ((st-local half4 (+ sA (+ (* a_r (u ,+osfq-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
              (decl ulong off (* (call ulong kp) (ul 1152)))
              (scope
                (decl (gptr-ro uchar) tgc (+ tpg off))
                (decl uint2 vg (ref (cast-ro uint2 tgc) tid))
                (decl half4 hdg (ref (cast-ro half4 (+ tgc (ul 1024))) hs4_idx))
                (decl uint vx (field vg x)) (decl uint vy (field vg y))
                (splice (%emit-osfq-unpack-sram L 'vx 'vy 'hdg 'sb_dst)))
              (barrier)
              (decl (gptr-ro uchar) tuc (+ tpu off))
              (decl uint2 vu (ref (cast-ro uint2 tuc) tid))
              (decl half4 hdu (ref (cast-ro half4 (+ tuc (ul 1024))) hs4_idx))
              (pragma-unroll)
              (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                (mma-frag mb)  (mma-load mb sB +osfq-sb-stride+ sg_n kk #f)
                (mma-frag ma0) (mma-load ma0 sA +osfq-sa-stride+ kk (u 0) #f)
                (mma-mulacc cg ma0 mb))
              (barrier)
              (scope
                (decl uint vx (field vu x)) (decl uint vy (field vu y))
                (splice (%emit-osfq-unpack-sram L 'vx 'vy 'hdu 'sb_dst)))
              (barrier)
              (pragma-unroll)
              (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                (mma-frag mb)  (mma-load mb sB +osfq-sb-stride+ sg_n kk #f)
                (mma-frag ma0) (mma-load ma0 sA +osfq-sa-stride+ kk (u 0) #f)
                (mma-mulacc cu ma0 mb))
              (barrier))
            (decl (lptr-rw float) sCg (lcast float sB))
            (decl (lptr-rw float) sCu (+ sCg (u 256)))
            (mma-store cg sCg 32 sg_n (u 0))
            (mma-store cu sCu 32 sg_n (u 0))
            (barrier)
            (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
              (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
              (if (< (+ n0 c) N)
                ((set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                       (* (call mg_act (ref sCg i) act_kind) (ref sCu i)))))))))))

;; ---------------------------------------------------------------------------
;; 5. Fused `RMSNorm + Narrow FP32 Dual-Linear Concat` (`mg_rmsnorm_f32_dual_concat_b`)
;; ---------------------------------------------------------------------------

(.def (FusedRmsNormF32DualConcatOp. self [TileOpBase.])
  op-family: 'ordered-spine-fused-rmsnorm-f32
  feature-name: 'ordered-spine-fused-rmsnorm-q4gpu
  impl-name: 'rmsnorm-f32-dual-linear-concat-fused
  op-kind: 'linear dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_rmsnorm_f32"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 4 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 16
  sram-bytes: 256 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_rmsnorm_f32_dual_concat_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_rmsnorm_f32_dual_concat_b
        ((ro uchar W0_raw 0) (ro uchar W1_raw 1) (ro float X 2) (ro float W_norm 3) (rw float Y 4)
         (const uint N0 5) (const uint N1 6) (const uint K 7) (const uint B 8) (const float eps 9))
        (decl uint b0 (* (gid-y) (u 4)))
        (decl uint tot (+ N0 N1))
        (if (>= b0 B) ((return)))
        (decl uint bm (call min (u 4) (- B b0)))
        (local-array float sSh 32)
        (local-array float sInv 8)
        (splice (%emit-rmsnorm-prologue-128 L 4 'sSh 'sInv))
        (decl uint r (+ (* (gid-x) (u 4)) sg))
        (if (>= r tot) ((return)))
        (decl (gptr-ro float) W0 (cast-ro float W0_raw))
        (decl (gptr-ro float) W1 (cast-ro float W1_raw))
        (decl (gptr-ro float) wr
          (?: (< r N0)
              (+ W0 (* (call ulong r) (call ulong K)))
              (+ W1 (* (call ulong (- r N0)) (call ulong K)))))
        (decl (gptr-ro float) x0 (+ X (* (call ulong b0) (call ulong K))))
        (decl (gptr-ro float) x1 (+ X (* (call ulong (call min (+ b0 (u 1)) (- B (u 1)))) (call ulong K))))
        (decl (gptr-ro float) x2 (+ X (* (call ulong (call min (+ b0 (u 2)) (- B (u 1)))) (call ulong K))))
        (decl (gptr-ro float) x3 (+ X (* (call ulong (call min (+ b0 (u 3)) (- B (u 1)))) (call ulong K))))
        (decl float inv0 (ref sInv (u 0))) (decl float inv1 (ref sInv (u 1)))
        (decl float inv2 (ref sInv (u 2))) (decl float inv3 (ref sInv (u 3)))
        (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
        (for (decl uint k (* lane (u 4))) (< k K) (+= k (u 128))
          (decl float4 wv (ld-ro float4 (+ wr k)))
          (decl float4 wn (ld-ro float4 (+ W_norm k)))
          (+= a0 (dot wv (* (* (ld-ro float4 (+ x0 k)) inv0) wn)))
          (if (> bm (u 1)) ((+= a1 (dot wv (* (* (ld-ro float4 (+ x1 k)) inv1) wn)))))
          (if (> bm (u 2)) ((+= a2 (dot wv (* (* (ld-ro float4 (+ x2 k)) inv2) wn)))))
          (if (> bm (u 3)) ((+= a3 (dot wv (* (* (ld-ro float4 (+ x3 k)) inv3) wn))))))
        (for-unroll (m '(0 1 2 3))
          (if (> bm (u ,m))
            ((decl float sv (warp-sum ,(%sym "a" m)))
             (if (== lane (u 0))
               ((set! (ref Y (+ (* (call ulong (+ b0 (u ,m))) (call ulong tot)) (call ulong r))) sv)))))))))

(def +ordered-spine-fused-quant-catalog+
  (list
    (.cc FusedRmsNormQ4RegLinearOp.  bm: 1  bn: 32 warps: 4 min-batch: 1 max-batch: 1)
    (.cc FusedRmsNormQ4RegLinearOp.  bm: 2  bn: 32 warps: 4 min-batch: 2 max-batch: 2)
    (.cc FusedRmsNormQ4RegLinearOp.  bm: 4  bn: 32 warps: 4 min-batch: 3 max-batch: 4)
    (.cc FusedRmsNormQ4TileLinearOp. bm: 8  bn: 32 warps: 4 min-batch: 5 max-batch: 8)
    (.cc FusedRmsNormQ4TileLinearOp. bm: 16 bn: 32 warps: 4 min-batch: 9 max-batch: 16)
    (.cc FusedRmsNormQ4RegGluOp.     bm: 1  bn: 32 warps: 4 min-batch: 1 max-batch: 1)
    (.cc FusedRmsNormQ4RegGluOp.     bm: 2  bn: 32 warps: 4 min-batch: 2 max-batch: 2)
    (.cc FusedRmsNormQ4RegGluOp.     bm: 4  bn: 32 warps: 4 min-batch: 3 max-batch: 4)
    (.cc FusedRmsNormQ4TileGluOp.    bm: 8  bn: 32 warps: 4 min-batch: 5 max-batch: 8)
    (.cc FusedRmsNormQ4TileGluOp.    bm: 16 bn: 32 warps: 8 min-batch: 9 max-batch: 16)
    FusedRmsNormF32DualConcatOp.))

(def (emit-ordered-spine-fused-quant-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +ordered-spine-fused-quant-catalog+ lowering))
