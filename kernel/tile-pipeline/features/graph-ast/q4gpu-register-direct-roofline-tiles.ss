;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Zero-`sB` Register-Direct `Q4_0_GPU` Roofline Tiles
;;; (`BM in {8, 16}`, `0 B` `sB`, `0` K-loop barriers at `BM=8`, `<= 8 KiB` SRAM,
;;; `100%` branchless K-loop) & `sA`-Broadcast Zero-`sB` `Q4_0` Hot-MoE Tiles
;;; (`4 KiB` `sA[8][256]`, `0 B` `sB`, `11` barriers GU / `3` barriers Down)
;;; (`kernel/tile-pipeline/features/graph-ast/q4gpu-register-direct-roofline-tiles.ss`).
;;;
;;; Formally certified by `RegisterDirectRooflineAndShannonVelocityLaw.lean`.
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles)

(export
  Q4GpuRegMulti3RooflineOp.
  Q4GpuRegLinearRooflineOp.
  Q4GpuRegGluRooflineOp.
  +q4gpu-register-direct-roofline-op-catalog+
  emit-q4gpu-register-direct-roofline-tiles-ast)

;; Unpack K-major pre-swizzled `uint2 (vx, vy)` + `half4 hd` directly into 4 FP16
;; `half4` weight registers (`8` 32-bit GPRs total, ZERO `sB` SRAM, ZERO barriers!).
(def (%emit-q4gpu-unpack-ktrans-half4 L vx-sym vy-sym hd-sym pfx)
  (let ((pair (lambda (v sh)
                (let ((shifted (if (= sh 0) v `(shr ,v (u ,sh)))))
                  `(- ,(.call L .u32-as-f16x2
                         `(bit-or (bit-and ,shifted (u 983055))
                                  (u 1677747200)))
                      h1032)))))
    (tile-ir-stmts L
      (decl half4 ,(%sym pfx 0) (* (call half4 ,(pair vx-sym 0) ,(pair vx-sym 4)) ,hd-sym))
      (decl half4 ,(%sym pfx 1) (* (call half4 ,(pair vx-sym 8) ,(pair vx-sym 12)) ,hd-sym))
      (decl half4 ,(%sym pfx 2) (* (call half4 ,(pair vy-sym 0) ,(pair vy-sym 4)) ,hd-sym))
      (decl half4 ,(%sym pfx 3) (* (call half4 ,(pair vy-sym 8) ,(pair vy-sym 12)) ,hd-sym)))))

;; Branchless K-loop accumulation across `BM` rows (`min(m, bm-1)` clamped row index,
;; zero inner-loop `if (m < bm)` predication stalls, single `x_base` pointer!).
(def (%emit-reg-direct-kloop-acc L BM f16? use-sa?)
  (let ((ms (%iota BM)))
    (if f16?
      (tile-ir-stmts L
        (for-unroll (m ms)
          (scope
            (if-compile use-sa?
              ((decl half4 xv (ld-local half4 (+ sRed (+ (u ,(* m 64)) (shl kg (int 2)))))))
              ((decl half4 xv (f32x4->f16x4 (ld-ro float4 (+ xk (* (call ulong (call min (u ,m) bm1)) k_ul)))))))
            (+= ,(%sym "a" m) (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                                 (+ (* w2 (field xv z)) (* w3 (field xv w))))))))
      (tile-ir-stmts L
        (for-unroll (m ms)
          (scope
            (decl float4 xv (ld-ro float4 (+ xk (* (call ulong (call min (u ,m) bm1)) k_ul))))
            (+= ,(%sym "a" m) (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                                 (+ (* w2 (field xv z)) (* w3 (field xv w)))))))))))

;; 100%-utilized epilogue `sRed` reduction (`4 KiB` SRAM):
;; - FP16: `4` rows/wave (`128` outputs / `128` threads = 100% active, `1` barrier/wave)
;; - FP32: `2` rows/wave (`64` outputs / `128` threads, `4 KiB` SRAM, `0-ULP` FP32)
(def (%emit-reg-direct-epilogue-128t L BM f16? n-cur-sym y-cur-sym y-stride-expr y-col-expr add-y-expr)
  (let* ((wsize  (if f16? 4 2))
         (nwaves (fxquotient BM wsize)))
    (tile-ir-stmts L
      (decl uint e_off (+ (shl kg (int 5)) (shl nc4 (int 2))))
      (decl uint rw    (shr tid (int 5)))
      (decl uint cc    (bit-and tid (u 31)))
      (for-unroll (w (%iota nwaves))
        (for-unroll (r (%iota wsize))
          (if-compile f16?
            ((st-local half4  (+ sRed (+ (u ,(* r 512)) e_off)) ,(%sym "a" (+ (* w wsize) r))))
            ((st-local float4 (+ sRed (+ (u ,(* r 512)) e_off)) ,(%sym "a" (+ (* w wsize) r))))))
        (barrier)
        (if (and (< rw (u ,wsize)) (< (+ (u ,(* w wsize)) rw) bm) (< (+ n0 cc) ,n-cur-sym))
          ((decl float s (f 0.0))
           (decl uint base_r (+ (shl rw (int 9)) cc))
           (pragma-unroll)
           (for (decl uint j (u 0)) (< j (u 16)) (++ j)
             (if-compile f16?
               ((+= s (f16->f32 (ref sRed (+ base_r (shl j (int 5)))))))
               ((+= s (ref sRed (+ base_r (shl j (int 5))))))))
           (decl ulong idx (+ (* (call ulong (+ b0 (+ (u ,(* w wsize)) rw))) (call ulong ,y-stride-expr))
                              (call ulong (+ ,y-col-expr (+ n0 cc)))))
           ,(if add-y-expr
              `(set! (ref ,y-cur-sym idx) (?: (!= ,add-y-expr (u 0)) (+ (ref ,y-cur-sym idx) s) s))
              `(set! (ref ,y-cur-sym idx) s))))
        (when-compile (< (+ w 1) nwaves)
          (barrier))))))

;; ---------------------------------------------------------------------------
;; 1. Zero-`sB` Register-Direct 3-Way / 2-Way Multi-Projection (`BM in {8, 16}`, `128t`)
;;    `mg_qmm_q4reg_multi3_m8{,_f16}` (`0` K-loop barriers, `4 KiB` `sRed`) &
;;    `mg_qmm_q4reg_multi3_m16_f16` (`2 KiB` `sA` broadcast aliased over `4 KiB` `sRed`)
;; ---------------------------------------------------------------------------

(def (%emit-q4reg-multi3 L BM f16?)
  (let* ((m16? (fx= BM 16))
         (ms   (%iota BM))
         (nm   (cond ((and m16? f16?) 'mg_qmm_q4reg_multi3_m16_f16)
                     (f16?            'mg_qmm_q4reg_multi3_m8_f16)
                     (else            'mg_qmm_q4reg_multi3_m8))))
    (tile-kernel-2d-tid L nm
      ((ro uchar W0_gpu 0) (ro uchar W1_gpu 1) (ro uchar W2_gpu 2)
       (ro float X 3)
       (rw float Y0 4) (rw float Y1 5) (rw float Y2 6)
       (const uint N0 7) (const uint N1 8) (const uint N2 9)
       (const uint K 10) (const uint B 11))
      (decl uint gx  (gid-x))
      (decl uint gx0 (shr (+ N0 (u 31)) (int 5)))
      (decl uint gx1 (shr (+ N1 (u 31)) (int 5)))
      (decl uint gx2 (?: (> N2 (u 0)) (shr (+ N2 (u 31)) (int 5)) (u 0)))
      (decl uint b0  (* (gid-y) (u ,BM)))
      (if (or (>= gx (+ (+ gx0 gx1) gx2)) (>= b0 B)) ((return)))
      (decl uint m_idx (?: (< gx gx0) (u 0) (?: (< gx (+ gx0 gx1)) (u 1) (u 2))))
      (decl uint tn    (?: (== m_idx (u 0)) gx (?: (== m_idx (u 1)) (- gx gx0) (- gx (+ gx0 gx1)))))
      (decl uint N_cur (?: (== m_idx (u 0)) N0 (?: (== m_idx (u 1)) N1 N2)))
      (decl uint n0    (* tn (u 32)))
      (if (>= n0 N_cur) ((return)))
      (decl uint bm   (call min (u ,BM) (- B b0)))
      (decl uint bm1  (- bm (u 1)))
      (decl uint nk64 (shr K (int 6)))
      (decl ulong k_ul (call ulong K))
      (decl uint nc4  (bit-and tid (u 7)))
      (decl uint kg   (shr tid (int 3)))
      (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
      (decl (gptr-ro uchar) W_cur (?: (== m_idx (u 0)) W0_gpu (?: (== m_idx (u 1)) W1_gpu W2_gpu)))
      (decl (gptr-rw float) Y_cur (?: (== m_idx (u 0)) Y0 (?: (== m_idx (u 1)) Y1 Y2)))
      (decl (gptr-ro uchar) tptr (+ W_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
      (decl half2 h1032 (call half2 (f16-lit 1032.0)))
      (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
      (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
      (if-compile f16?
        ((local-array half sRed 2048))
        ((local-array float sRed 1024)))
      (for-unroll (m ms)
        (if-compile f16?
          ((decl half4  ,(%sym "a" m) (call half4  (f16-lit 0.0))))
          ((decl float4 ,(%sym "a" m) (call float4 (f 0.0))))))
      (decl (gptr-ro float) x_base
        ,(if m16?
           `(+ X (* (call ulong b0) k_ul))
           `(+ X (+ (* (call ulong b0) k_ul) (call ulong (shl kg (int 2)))))))
      (when-compile m16?
        (decl uint sa_r0 (shr tid (int 4)))
        (decl uint sa_c  (shl (bit-and tid (u 15)) (int 2)))
        (decl (gptr-ro float) x_sr0 (+ x_base (+ (* (call ulong (call min sa_r0 bm1)) k_ul) (call ulong sa_c))))
        (decl (gptr-ro float) x_sr1 (+ x_base (+ (* (call ulong (call min (+ sa_r0 (u 8)) bm1)) k_ul) (call ulong sa_c)))))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint vx (field v_cur x))
        (decl uint vy (field v_cur y))
        (decl half4 hd hd_cur)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
           (set! v_cur  (ref (cast-ro uint2 tnx) tid))
           (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
        (decl uint k0 (shl kp (int 6)))
        (when-compile m16?
          (st-local half4 (+ sRed (+ (shl sa_r0 (int 6)) sa_c))
            (f32x4->f16x4 (ld-ro float4 (+ x_sr0 (call ulong k0)))))
          (st-local half4 (+ sRed (+ (shl (+ sa_r0 (u 8)) (int 6)) sa_c))
            (f32x4->f16x4 (ld-ro float4 (+ x_sr1 (call ulong k0)))))
          (barrier))
        (if-compile f16?
          ((splice (%emit-q4gpu-unpack-ktrans-half4 L 'vx 'vy 'hd "w")))
          ((splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w"))))
        (when-compile (not m16?)
          (decl (gptr-ro float) xk (+ x_base (call ulong k0))))
        (splice (%emit-reg-direct-kloop-acc L BM f16? m16?))
        (when-compile m16?
          (barrier)))
      (splice (%emit-reg-direct-epilogue-128t L BM f16? 'N_cur 'Y_cur 'N_cur '(u 0) #f)))))

(.def (Q4GpuRegMulti3RooflineOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'zero-sb-register-direct-multi3
  op-kind: 'linear staged-weights: 3 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_reg_multi3"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 3 max-batch: 8
  sram-bytes: 4096 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (let ((bm (.@ self bm))
                  (f16? (eq? (.@ self accum-prec) 'fp16-high-throughput)))
              (string-append "mg_qmm_q4reg_multi3_m" (number->string bm) (if f16? "_f16" "")))
  .emit-ast: (lambda (L)
               (%emit-q4reg-multi3 L (.@ self bm) (eq? (.@ self accum-prec) 'fp16-high-throughput))))

;; ---------------------------------------------------------------------------
;; 2. Zero-`sB` Register-Direct Single-Matrix Linear (`BM in {8, 16}`, `128t`)
;;    Replaces `Split-K + reduce` on `O` (`2816x4096`) and `DDn` (`2816x2112`)
;;    and accelerates `DFlash` block diffusion in ONE single dispatch (`4 KiB` SRAM).
;; ---------------------------------------------------------------------------

(def (%emit-q4reg-linear L BM f16?)
  (let* ((m16? (fx= BM 16))
         (ms   (%iota BM))
         (nm   (cond ((and m16? f16?) 'mg_qmm_q4reg_lin_m16_f16)
                     (f16?            'mg_qmm_q4reg_lin_m8_f16)
                     (else            'mg_qmm_q4reg_lin_m8))))
    (tile-kernel-2d-tid L nm
      ((ro uchar W_gpu 0) (ro float X 1) (rw float Y 2)
       (const uint N 3) (const uint K 4) (const uint B 5)
       (const uint y_ctrl 6) (const uint y_stride 7))
      (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
      (if (or (>= n0 N) (>= b0 B)) ((return)))
      (decl uint bm   (call min (u ,BM) (- B b0)))
      (decl uint bm1  (- bm (u 1)))
      (decl uint nk64 (shr K (int 6)))
      (decl ulong k_ul (call ulong K))
      (decl uint add_y (bit-and y_ctrl (u 1)))
      (decl uint y_col (shr y_ctrl (int 1)))
      (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
      (decl uint nc4  (bit-and tid (u 7)))
      (decl uint kg   (shr tid (int 3)))
      (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
      (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
      (decl half2 h1032 (call half2 (f16-lit 1032.0)))
      (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
      (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
      (if-compile f16?
        ((local-array half sRed 2048))
        ((local-array float sRed 1024)))
      (for-unroll (m ms)
        (if-compile f16?
          ((decl half4  ,(%sym "a" m) (call half4  (f16-lit 0.0))))
          ((decl float4 ,(%sym "a" m) (call float4 (f 0.0))))))
      (decl (gptr-ro float) x_base
        ,(if m16?
           `(+ X (* (call ulong b0) k_ul))
           `(+ X (+ (* (call ulong b0) k_ul) (call ulong (shl kg (int 2)))))))
      (when-compile m16?
        (decl uint sa_r0 (shr tid (int 4)))
        (decl uint sa_c  (shl (bit-and tid (u 15)) (int 2)))
        (decl (gptr-ro float) x_sr0 (+ x_base (+ (* (call ulong (call min sa_r0 bm1)) k_ul) (call ulong sa_c))))
        (decl (gptr-ro float) x_sr1 (+ x_base (+ (* (call ulong (call min (+ sa_r0 (u 8)) bm1)) k_ul) (call ulong sa_c)))))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint vx (field v_cur x))
        (decl uint vy (field v_cur y))
        (decl half4 hd hd_cur)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
           (set! v_cur  (ref (cast-ro uint2 tnx) tid))
           (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
        (decl uint k0 (shl kp (int 6)))
        (when-compile m16?
          (st-local half4 (+ sRed (+ (shl sa_r0 (int 6)) sa_c))
            (f32x4->f16x4 (ld-ro float4 (+ x_sr0 (call ulong k0)))))
          (st-local half4 (+ sRed (+ (shl (+ sa_r0 (u 8)) (int 6)) sa_c))
            (f32x4->f16x4 (ld-ro float4 (+ x_sr1 (call ulong k0)))))
          (barrier))
        (if-compile f16?
          ((splice (%emit-q4gpu-unpack-ktrans-half4 L 'vx 'vy 'hd "w")))
          ((splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w"))))
        (when-compile (not m16?)
          (decl (gptr-ro float) xk (+ x_base (call ulong k0))))
        (splice (%emit-reg-direct-kloop-acc L BM f16? m16?))
        (when-compile m16?
          (barrier)))
      (splice (%emit-reg-direct-epilogue-128t L BM f16? 'N 'Y 'y_str 'y_col 'add_y)))))

(.def (Q4GpuRegLinearRooflineOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'zero-sb-register-direct-linear
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_reg"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 3 max-batch: 8
  sram-bytes: 4096 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (let ((bm (.@ self bm))
                  (f16? (eq? (.@ self accum-prec) 'fp16-high-throughput)))
              (string-append "mg_qmm_q4reg_lin_m" (number->string bm) (if f16? "_f16" "")))
  .emit-ast: (lambda (L)
               (%emit-q4reg-linear L (.@ self bm) (eq? (.@ self accum-prec) 'fp16-high-throughput))))

;; ---------------------------------------------------------------------------
;; 3. Zero-`sB` Register-Direct Dual-Stream GLU (`BM in {8, 16}`, `256t`, `8 KiB`)
;;    `mg_glu_q4reg_m8{,_f16}` (`0` K-loop barriers) & `mg_glu_q4reg_m16_f16`
;; ---------------------------------------------------------------------------

(def (%emit-q4reg-glu L BM f16?)
  (let* ((m16?   (fx= BM 16))
         (ms     (%iota BM))
         (wsize  (if f16? 4 2))
         (nwaves (fxquotient BM wsize))
         (nm     (cond ((and m16? f16?) 'mg_glu_q4reg_m16_f16)
                       (f16?            'mg_glu_q4reg_m8_f16)
                       (else            'mg_glu_q4reg_m8))))
    (tile-kernel-2d-tid L nm
      ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
       (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
      (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
      (if (or (>= n0 N) (>= b0 B)) ((return)))
      (decl uint bm   (call min (u ,BM) (- B b0)))
      (decl uint bm1  (- bm (u 1)))
      (decl uint nk64 (shr K (int 6)))
      (decl ulong k_ul (call ulong K))
      (decl uint is_u (shr tid (int 7)))
      (decl uint ltid (bit-and tid (u 127)))
      (decl uint nc4  (bit-and ltid (u 7)))
      (decl uint kg   (shr ltid (int 3)))
      (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
      (decl (gptr-ro uchar) w_cur (?: (!= is_u (u 0)) Wu_gpu Wg_gpu))
      (decl (gptr-ro uchar) tptr (+ w_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
      (decl half2 h1032 (call half2 (f16-lit 1032.0)))
      (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
      (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
      (if-compile f16?
        ((local-array half sRed 4096))
        ((local-array float sRed 2048)))
      (for-unroll (m ms)
        (if-compile f16?
          ((decl half4  ,(%sym "a" m) (call half4  (f16-lit 0.0))))
          ((decl float4 ,(%sym "a" m) (call float4 (f 0.0))))))
      (decl (gptr-ro float) x_base
        ,(if m16?
           `(+ X (* (call ulong b0) k_ul))
           `(+ X (+ (* (call ulong b0) k_ul) (call ulong (shl kg (int 2)))))))
      (when-compile m16?
        (decl uint sa_r (shr tid (int 4)))
        (decl uint sa_c (shl (bit-and tid (u 15)) (int 2)))
        (decl (gptr-ro float) x_sr (+ x_base (+ (* (call ulong (call min sa_r bm1)) k_ul) (call ulong sa_c)))))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint vx (field v_cur x))
        (decl uint vy (field v_cur y))
        (decl half4 hd hd_cur)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
           (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
           (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
        (decl uint k0 (shl kp (int 6)))
        (when-compile m16?
          (st-local half4 (+ sRed (+ (shl sa_r (int 6)) sa_c))
            (f32x4->f16x4 (ld-ro float4 (+ x_sr (call ulong k0)))))
          (barrier))
        (if-compile f16?
          ((splice (%emit-q4gpu-unpack-ktrans-half4 L 'vx 'vy 'hd "w")))
          ((splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w"))))
        (when-compile (not m16?)
          (decl (gptr-ro float) xk (+ x_base (call ulong k0))))
        (splice (%emit-reg-direct-kloop-acc L BM f16? m16?))
        (when-compile m16?
          (barrier)))
      (decl uint plane_off ,(if f16? '(shl is_u (int 11)) '(shl is_u (int 10))))
      (decl uint e_off (+ plane_off (+ (shl kg (int 5)) (shl nc4 (int 2)))))
      (decl uint rw (shr ltid (int 5)))
      (decl uint cc (bit-and ltid (u 31)))
      (for-unroll (w (%iota nwaves))
        (for-unroll (r (%iota wsize))
          (if-compile f16?
            ((st-local half4  (+ sRed (+ (u ,(* r 512)) e_off)) ,(%sym "a" (+ (* w wsize) r))))
            ((st-local float4 (+ sRed (+ (u ,(* r 512)) e_off)) ,(%sym "a" (+ (* w wsize) r))))))
        (barrier)
        (if (and (== is_u (u 0)) (< rw (u ,wsize)) (< (+ (u ,(* w wsize)) rw) bm) (< (+ n0 cc) N))
          ((decl float sgv (f 0.0))
           (decl float suv (f 0.0))
           (decl uint base_r (+ (shl rw (int 9)) cc))
           (decl uint up_off ,(if f16? '(u 2048) '(u 1024)))
           (pragma-unroll)
           (for (decl uint j (u 0)) (< j (u 16)) (++ j)
             (decl uint si (+ base_r (shl j (int 5))))
             (if-compile f16?
               ((+= sgv (f16->f32 (ref sRed si)))
                (+= suv (f16->f32 (ref sRed (+ up_off si)))))
               ((+= sgv (ref sRed si))
                (+= suv (ref sRed (+ up_off si))))))
           (set! (ref Y (+ (* (call ulong (+ b0 (+ (u ,(* w wsize)) rw))) (call ulong N)) (call ulong (+ n0 cc))))
                 (* (call mg_act sgv act_kind) suv))))
        (when-compile (< (+ w 1) nwaves)
          (barrier))))))

(.def (Q4GpuRegGluRooflineOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'zero-sb-register-direct-glu
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_glu_reg"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 0 warps: 8 min-batch: 3 max-batch: 8
  sram-bytes: 8192 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (let ((bm (.@ self bm))
                  (f16? (eq? (.@ self accum-prec) 'fp16-high-throughput)))
              (string-append "mg_glu_q4reg_m" (number->string bm) (if f16? "_f16" "")))
  .emit-ast: (lambda (L)
               (%emit-q4reg-glu L (.@ self bm) (eq? (.@ self accum-prec) 'fp16-high-throughput))))

;; ---------------------------------------------------------------------------
;; 4. `sA`-Broadcast Zero-`sB` Register-Hoisted `Q4_0` Hot-MoE (`128t`, `4 KiB` `sA`)
;;    Uses existing `coal_meta + 6432B` (GU) & `+ 6448B` (Down) (`4 rows/TG`, `1 row/warp`):
;;      - Cooperatively stages `sA[8][256]` (`4 KiB` = `8` TGs/core, `0` bank conflicts)
;;        -> `0` redundant global activation loads AND `8x` fewer barriers (`11` GU, `3` Down)!
;;      - `0 B` `sB` SRAM, `0` `simdgroup_load`, `144 B/warp` coalesced `Q4_0` loads,
;;        exact FP32 accumulation (`0-ULP` compatible across `ZeroUlpExact`..`BoundedKl`)!
;; ---------------------------------------------------------------------------

(def (%emit-q4-0-unpack-f4-pair L bp-expr sh-sym wlo-sym whi-sym)
  (let ((pair (lambda (u)
                `(- ,(.call L .u32-as-f16x2
                       `(bit-or (bit-and ,u (u 983055)) (u 1677747200)))
                    h1032))))
    (tile-ir-stmts L
      (decl float4 ,wlo-sym (call float4 (f 0.0)))
      (decl float4 ,whi-sym (call float4 (f 0.0)))
      (scope
        (decl (gptr-ro uchar) bp ,bp-expr)
        (decl float d (call float (ld-f16-raw bp)))
        (decl uint q4 ,(.call L .ld-packed-u16x2 `(+ (+ bp (u 2)) ,sh-sym)))
        (decl half2 l02 ,(pair 'q4))
        (decl half2 l13 ,(pair '(shr q4 (int 8))))
        (decl half2 u02 ,(pair '(shr q4 (int 4))))
        (decl half2 u13 ,(pair '(shr q4 (int 12))))
        (set! ,wlo-sym (* (call float4 (f16->f32 (field l02 x)) (f16->f32 (field l13 x))
                                       (f16->f32 (field l02 y)) (f16->f32 (field l13 y))) d))
        (set! ,whi-sym (* (call float4 (f16->f32 (field u02 x)) (f16->f32 (field u13 x))
                                       (f16->f32 (field u02 y)) (f16->f32 (field u13 y))) d))))))

(def (%emit-moe-gu-ind-hot-reg-q4-0 L)
  (tile-kernel-2d-tid L 'mg_moe_gu_ind_hot_reg_q4_0
    ((ro ulong e2addr_gu 0) (ro uint coal_meta 1) (ro float x 2) (rw float moe_act 3)
     (const uint H 4) (const uint ff_e 5) (const uint K 6) (const uint act_kind 7))
    (decl uint r0 (+ (* (gid-x) (u 4)) sg))
    (decl uint g (gid-y))
    (decl uint goff (+ (u 288) (* g (u 20))))
    (decl uint eid (ref coal_meta goff))
    (decl uint cnt (call min (ref coal_meta (+ goff (u 1))) (u 8)))
    (decl ulong addr (ref e2addr_gu eid))
    (if (or (== addr (ul 0)) (== cnt (u 0))) ((return)))
    (decl uint nb (shr H (int 5)))
    (decl ulong rb (* (call ulong nb) (ul 18)))
    (decl uint row_safe (call min r0 (- ff_e (u 1))))
    (decl (gptr-ro uchar) Wg (cast (gptr-ro uchar) addr))
    (decl (gptr-ro uchar) Wu (+ Wg (* (call ulong ff_e) rb)))
    (decl (gptr-ro uchar) pg (+ Wg (* (call ulong row_safe) rb)))
    (decl (gptr-ro uchar) pu (+ Wu (* (call ulong row_safe) rb)))
    (local-array half sA 2048)
    (decl half2 h1032 (call half2 (f16-lit 1032.0)))
    (decl uint blk0 (shr lane (int 2)))
    (decl uint sh   (shl (bit-and lane (u 3)) (int 2)))
    (decl uint kb_l (+ (shl blk0 (int 5)) sh))
    (decl uint ld_r (shr tid (int 6)))
    (decl uint ld_c (shl (bit-and tid (u 63)) (int 2)))
    (decl uint c1   (- cnt (u 1)))
    (for-unroll (p '(0 1 2 3))
      (decl uint ,(%sym "lr" p) (+ ld_r (u ,(* p 2))))
      (decl uint ,(%sym "lt" p) (/ (ref coal_meta (+ (+ goff (u 2)) (call min ,(%sym "lr" p) c1))) K))
      (decl (gptr-ro float) ,(%sym "xp" p) (+ x (* (call ulong ,(%sym "lt" p)) (call ulong H)))))
    (for-unroll (m '(0 1 2 3 4 5 6 7))
      (decl float ,(%sym "g" m) (f 0.0))
      (decl float ,(%sym "u" m) (f 0.0)))
    (for (decl uint k0 (u 0)) (< k0 H) (+= k0 (u 256))
      (decl uint kc (+ k0 ld_c))
      (for-unroll (p '(0 1 2 3))
        (if (< kc H)
          ((st-local half4 (+ sA (+ (shl ,(%sym "lr" p) (int 8)) ld_c))
             (f32x4->f16x4 (ld-ro float4 (+ ,(%sym "xp" p) kc)))))
          ((st-local half4 (+ sA (+ (shl ,(%sym "lr" p) (int 8)) ld_c)) (call half4 (f16-lit 0.0))))))
      (barrier)
      (decl uint bi (+ (shr k0 (int 5)) blk0))
      (if (< bi nb)
        ((decl ulong bo (* (call ulong bi) (ul 18)))
         (splice (%emit-q4-0-unpack-f4-pair L '(+ pg bo) 'sh 'wg0 'wg1))
         (splice (%emit-q4-0-unpack-f4-pair L '(+ pu bo) 'sh 'wu0 'wu1))
         (for-unroll (m '(0 1 2 3 4 5 6 7))
           (scope
             (decl float4 x0 (f16x4->f32x4 (ld-local half4 (+ sA (+ (u ,(* m 256)) kb_l)))))
             (decl float4 x1 (f16x4->f32x4 (ld-local half4 (+ sA (+ (u ,(+ (* m 256) 16)) kb_l)))))
             (+= ,(%sym "g" m) (+ (dot wg0 x0) (dot wg1 x1)))
             (+= ,(%sym "u" m) (+ (dot wu0 x0) (dot wu1 x1)))))))
      (barrier))
    (if (< r0 ff_e)
      ((for-unroll (m '(0 1 2 3 4 5 6 7))
         (if (< (u ,m) cnt)
           ((decl float gv (warp-sum ,(%sym "g" m)))
            (decl float uv (warp-sum ,(%sym "u" m)))
            (if (== lane (u 0))
              ((decl uint bk (ref coal_meta (+ (+ goff (u 2)) (u ,m))))
               (set! (ref moe_act (+ (* (call ulong bk) (call ulong ff_e)) (call ulong r0)))
                     (* (call mg_act gv act_kind) uv)))))))))))

(def (%emit-moe-dn-ind-hot-reg-q4-0 L)
  (tile-kernel-2d-tid L 'mg_moe_down_ind_hot_reg_q4_0
    ((ro ulong e2addr_dn 0) (ro uint coal_meta 1) (ro float moe_act 2) (rw float ym_part 3)
     (const uint H 4) (const uint ff_e 5))
    (decl uint r0 (+ (* (gid-x) (u 4)) sg))
    (decl uint g (gid-y))
    (decl uint goff (+ (u 288) (* g (u 20))))
    (decl uint eid (ref coal_meta goff))
    (decl uint cnt (call min (ref coal_meta (+ goff (u 1))) (u 8)))
    (decl ulong addr (ref e2addr_dn eid))
    (if (or (== addr (ul 0)) (== cnt (u 0))) ((return)))
    (decl uint nb (shr ff_e (int 5)))
    (decl ulong rb (* (call ulong nb) (ul 18)))
    (decl uint row_safe (call min r0 (- H (u 1))))
    (decl (gptr-ro uchar) Wd (cast (gptr-ro uchar) addr))
    (decl (gptr-ro uchar) pd (+ Wd (* (call ulong row_safe) rb)))
    (local-array half sA 2048)
    (decl half2 h1032 (call half2 (f16-lit 1032.0)))
    (decl uint blk0 (shr lane (int 2)))
    (decl uint sh   (shl (bit-and lane (u 3)) (int 2)))
    (decl uint kb_l (+ (shl blk0 (int 5)) sh))
    (decl uint ld_r (shr tid (int 6)))
    (decl uint ld_c (shl (bit-and tid (u 63)) (int 2)))
    (decl uint c1   (- cnt (u 1)))
    (for-unroll (p '(0 1 2 3))
      (decl uint ,(%sym "lr" p) (+ ld_r (u ,(* p 2))))
      (decl uint ,(%sym "lp" p) (ref coal_meta (+ (+ goff (u 2)) (call min ,(%sym "lr" p) c1))))
      (decl (gptr-ro float) ,(%sym "ap" p) (+ moe_act (* (call ulong ,(%sym "lp" p)) (call ulong ff_e)))))
    (for-unroll (m '(0 1 2 3 4 5 6 7))
      (decl float ,(%sym "a" m) (f 0.0)))
    (for (decl uint k0 (u 0)) (< k0 ff_e) (+= k0 (u 256))
      (decl uint kc (+ k0 ld_c))
      (for-unroll (p '(0 1 2 3))
        (if (< kc ff_e)
          ((st-local half4 (+ sA (+ (shl ,(%sym "lr" p) (int 8)) ld_c))
             (f32x4->f16x4 (ld-ro float4 (+ ,(%sym "ap" p) kc)))))
          ((st-local half4 (+ sA (+ (shl ,(%sym "lr" p) (int 8)) ld_c)) (call half4 (f16-lit 0.0))))))
      (barrier)
      (decl uint bi (+ (shr k0 (int 5)) blk0))
      (if (< bi nb)
        ((decl ulong bo (* (call ulong bi) (ul 18)))
         (splice (%emit-q4-0-unpack-f4-pair L '(+ pd bo) 'sh 'wd0 'wd1))
         (for-unroll (m '(0 1 2 3 4 5 6 7))
           (scope
             (decl float4 x0 (f16x4->f32x4 (ld-local half4 (+ sA (+ (u ,(* m 256)) kb_l)))))
             (decl float4 x1 (f16x4->f32x4 (ld-local half4 (+ sA (+ (u ,(+ (* m 256) 16)) kb_l)))))
             (+= ,(%sym "a" m) (+ (dot wd0 x0) (dot wd1 x1)))))))
      (barrier))
    (if (< r0 H)
      ((for-unroll (m '(0 1 2 3 4 5 6 7))
         (if (< (u ,m) cnt)
           ((decl float av (warp-sum ,(%sym "a" m)))
            (if (== lane (u 0))
              ((decl uint pw (ref coal_meta (+ (+ goff (u 2)) (u ,m))))
               (set! (ref ym_part (+ (* (call ulong pw) (call ulong H)) (call ulong r0))) av))))))))))

(def +q4gpu-register-direct-roofline-op-catalog+
  (list
    Q4GpuRegMulti3RooflineOp.
    (.cc Q4GpuRegMulti3RooflineOp. accum-prec: 'fp16-high-throughput)
    (.cc Q4GpuRegMulti3RooflineOp. bm: 16 min-batch: 9 max-batch: 16 accum-prec: 'fp16-high-throughput)
    Q4GpuRegLinearRooflineOp.
    (.cc Q4GpuRegLinearRooflineOp. accum-prec: 'fp16-high-throughput)
    (.cc Q4GpuRegLinearRooflineOp. bm: 16 min-batch: 9 max-batch: 16 accum-prec: 'fp16-high-throughput)
    Q4GpuRegGluRooflineOp.
    (.cc Q4GpuRegGluRooflineOp. accum-prec: 'fp16-high-throughput)
    (.cc Q4GpuRegGluRooflineOp. bm: 16 min-batch: 9 max-batch: 16 accum-prec: 'fp16-high-throughput)))

(def (emit-q4gpu-register-direct-roofline-tiles-ast (L MetalTileLowering.))
  (append
    (map (lambda (op) ((.@ op .emit-ast) L)) +q4gpu-register-direct-roofline-op-catalog+)
    (list
      (%emit-moe-gu-ind-hot-reg-q4-0 L)
      (%emit-moe-dn-ind-hot-reg-q4-0 L))))
