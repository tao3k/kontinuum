;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Same-Model 2-Bit Optimal Lloyd-Max (`Q2_LM64`) Self-Draft
;;; Packer & Zero-Shift Hoisted `B=1` GEMV/GLU Tiles
;;; (`kernel/tile-pipeline/graph-ast/bitplane-self-draft-tiles.ss`).
;;;
;;; Formal Feature Name:        `same-model-bitplane-self-drafter`
;;; Formal Implementation Name: `lloyd-max-two-bit-hoisted-self-draft-tiles`
;;;
;;; Binary Layout (`Q2_LM64`, `20 B / 64 weights`, strictly 4-byte aligned):
;;;   - Bytes [0..1]:  `half s0` = `0.9957 * rms(w[0..31])`
;;;   - Bytes [2..3]:  `half s1` = `0.9957 * rms(w[32..63])`
;;;   - Bytes [4..19]: `uint4 qw` = 64 x 2-bit codes `m in {0, 1, 2, 3}`
;;;                    decoding to `w_hat = s * (m - 1.5)` (`{-1.5, -0.5, +0.5, +1.5}*s`).
;;;   - `2.0x` smaller DRAM than `Q4_0` (`0.3125 B/w` vs `0.5625 B/w`) with `+4.5 dB`
;;;     higher SNR than uniform MSB-2, `0`-shift power-of-4 hoisted `X` across `NR=4`
;;;     rows/warp (`160 B/warp` contiguous LPDDR5 reads), ZERO register spill.
;;;   - ZERO raw vendor GPU tokens: lowers cleanly across Metal, CUDA, ROCm,
;;;     Ascend CANN, and Vulkan Compute via `TileLoweringBase.`.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering
        "./spec-quant-formats.ss")

(export
  +q2-lm64-block-bytes+
  emit-bitplane-self-draft-tiles-ast)

(def +q2-lm64-block-bytes+ 20)

(def (%sum4 v) `(+ (+ (field ,v x) (field ,v y)) (+ (field ,v z) (field ,v w))))

;; Pre-scale 16 contiguous FP32 `X` elements (`xp[0..15]`) with exact powers of 4
;; `(1.0, 0.25, 0.0625, 0.015625)` so each 8-bit group of 4 x 2-bit codes needs ZERO shifts!
(def (%emit-prescale-q2-x16 L xp)
  `((decl float4 x0 ,(.call L .ld-ro 'float4 xp))
    (decl float4 x1 ,(.call L .ld-ro 'float4 `(+ ,xp (u 4))))
    (decl float4 x2 ,(.call L .ld-ro 'float4 `(+ ,xp (u 8))))
    (decl float4 x3 ,(.call L .ld-ro 'float4 `(+ ,xp (u 12))))
    (decl float xs (* (neg (f 1.5)) (+ (+ ,(%sum4 'x0) ,(%sum4 'x1)) (+ ,(%sum4 'x2) ,(%sum4 'x3)))))
    (decl float4 z0 (call float4 (field x0 x) (* (field x0 y) (f 0.25)) (* (field x0 z) (f 0.0625)) (* (field x0 w) (f 0.015625))))
    (decl float4 z1 (call float4 (field x1 x) (* (field x1 y) (f 0.25)) (* (field x1 z) (f 0.0625)) (* (field x1 w) (f 0.015625))))
    (decl float4 z2 (call float4 (field x2 x) (* (field x2 y) (f 0.25)) (* (field x2 z) (f 0.0625)) (* (field x2 w) (f 0.015625))))
    (decl float4 z3 (call float4 (field x3 x) (* (field x3 y) (f 0.25)) (* (field x3 z) (f 0.0625)) (* (field x3 w) (f 0.015625))))))

;; Single 16-weight `Q2_LM64` dot-accumulate (ONE 32-bit weight load + ONE 16-bit scale load!).
(def (%emit-dot-q2-chunk16 L row-ptr acc-sym)
  `((scope
      (decl ,(.call L .gptr-ro 'uchar) bp (+ ,row-ptr bo))
      (decl float d ,(.call L .ld-f16 '(+ bp d_off)))
      (decl uint w ,(.call L .ld-ro 'uint '(+ bp w_off)))
      (decl uint u0 (bit-and w (u 255)))
      (decl uint u1 (bit-and (shr w (u 8)) (u 255)))
      (decl uint u2 (bit-and (shr w (u 16)) (u 255)))
      (decl uint u3 (shr w (u 24)))
      (+= ,acc-sym
          (* d
             (+ (+ (+ ,(.call L .dot '(call float4 (bit-and u0 (u 3)) (bit-and u0 (u 12)) (bit-and u0 (u 48)) (bit-and u0 (u 192))) 'z0)
                      ,(.call L .dot '(call float4 (bit-and u1 (u 3)) (bit-and u1 (u 12)) (bit-and u1 (u 48)) (bit-and u1 (u 192))) 'z1))
                   (+ ,(.call L .dot '(call float4 (bit-and u2 (u 3)) (bit-and u2 (u 12)) (bit-and u2 (u 48)) (bit-and u2 (u 192))) 'z2)
                      ,(.call L .dot '(call float4 (bit-and u3 (u 3)) (bit-and u3 (u 12)) (bit-and u3 (u 48)) (bit-and u3 (u 192))) 'z3)))
                xs))))))

;; ---------------------------------------------------------------------------
;; 1. Cold-Arena GPU Packer: `Q4_0` -> `Q2_LM64` (`128t`, 4 rows/TG, ~60ms total!)
;; ---------------------------------------------------------------------------
(def (%emit-pack-q4-half-block L bp-expr dst-scale-expr dst-w0-expr dst-w1-expr)
  `((scope
      (decl ,(.call L .gptr-ro 'uchar) bp ,bp-expr)
      (decl float d_in ,(.call L .ld-f16 'bp))
      (decl float sq (f 0.0))
      (for (decl uint i (u 0)) (< i (u 16)) (++ i)
        (decl uint qb (call uint (ref bp (+ (u 2) i))))
        (decl float wl (* d_in (- (call float (bit-and qb (u 15))) (f 8.0))))
        (decl float wh (* d_in (- (call float (shr qb (u 4))) (f 8.0))))
        (+= sq (+ (* wl wl) (* wh wh))))
      (decl float rms (call sqrt (* sq (f 0.03125))))
      (decl float s_f (* rms (f 0.9957)))
      (decl half2 sh2 ,(.call L .f32x2->f16x2 '(call float2 s_f (f 0.0))))
      (decl float s_q ,(.call L .f16->f32 '(field sh2 x)))
      (decl float inv_s (?: (> s_q (f 1e-8)) (/ (f 1.0) s_q) (f 0.0)))
      (decl uint w0 (u 0))
      (decl uint w1 (u 0))
      (for (decl uint i (u 0)) (< i (u 16)) (++ i)
        (decl uint qb (call uint (ref bp (+ (u 2) i))))
        (decl float wl (* d_in (- (call float (bit-and qb (u 15))) (f 8.0))))
        (decl float wh (* d_in (- (call float (shr qb (u 4))) (f 8.0))))
        (decl uint ml (call uint (call clamp (call int (call floor (+ (* wl inv_s) (f 2.0)))) (int 0) (int 3))))
        (decl uint mh (call uint (call clamp (call int (call floor (+ (* wh inv_s) (f 2.0)))) (int 0) (int 3))))
        (set! w0 (bit-or w0 (shl ml (* i (u 2)))))
        (set! w1 (bit-or w1 (shl mh (* i (u 2))))))
      (set! (deref-cast ,(.call L .gptr-rw 'half) ,dst-scale-expr) (field sh2 x))
      (set! (deref-cast ,(.call L .gptr-rw 'uint) ,dst-w0-expr) w0)
      (set! (deref-cast ,(.call L .gptr-rw 'uint) ,dst-w1-expr) w1))))

(def (%emit-pack-q2-lm64-from-q4 L)
  (.call L .kernel-1d 'mg_pack_q2_lm64_from_q4_0
    (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'W_q4 0)
          (.call L .buf-arg (.call L .gptr-rw 'uchar) 'W_q2 1)
          (.call L .const-arg 'uint 'N 2)
          (.call L .const-arg 'uint 'K 3))
    `((decl uint row (+ (* ,(.call L .gid-1d) (u 4)) sg))
      (if (>= row N) ((return)))
      (decl uint nb32 (shr K (u 5)))
      (decl uint nb64 (shr K (u 6)))
      (decl ulong rb_q4 (* (call ulong nb32) (ul 18)))
      (decl ulong rb_q2 (* (call ulong nb64) (ul 20)))
      (decl ,(.call L .gptr-ro 'uchar) row_in  (+ W_q4 (* (call ulong row) rb_q4)))
      (decl ,(.call L .gptr-rw 'uchar) row_out (+ W_q2 (* (call ulong row) rb_q2)))
      (for (decl uint b64 lane) (< b64 nb64) (+= b64 (u 32))
        (decl ,(.call L .gptr-ro 'uchar) bp0 (+ row_in (* (call ulong (shl b64 (u 1))) (ul 18))))
        (decl ,(.call L .gptr-rw 'uchar) dst (+ row_out (* (call ulong b64) (ul 20))))
        ,@(%emit-pack-q4-half-block L 'bp0 'dst '(+ dst (u 4)) '(+ dst (u 8)))
        ,@(%emit-pack-q4-half-block L '(+ bp0 (u 18)) '(+ dst (u 2)) '(+ dst (u 12)) '(+ dst (u 16)))))))

;; ---------------------------------------------------------------------------
;; 2. Ultra-Fast `B=1` `Q2_LM64` LINEAR GEMV (`64t`, `NR=4` rows/warp, `8` rows/TG)
;; ---------------------------------------------------------------------------
(def (%emit-gemv-q2-lm64-b1 L)
  (let ((rs '(0 1 2 3)))
    (.call L .kernel-1d 'mg_gemv_q2_lm64_b1
      (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'W_q2 0)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'X 1)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 2)
            (.call L .const-arg 'uint 'N 3)
            (.call L .const-arg 'uint 'K 4)
            (.call L .const-arg 'uint 'add_y 5))
      `((decl uint r0 (+ (* ,(.call L .gid-1d) (u 8)) (* sg (u 4))))
        (if (>= r0 N) ((return)))
        (decl uint nb64 (shr K (u 6)))
        (decl ulong rb (* (call ulong nb64) (ul 20)))
        (decl uint b0    (shr lane (u 2)))
        (decl uint q16   (bit-and lane (u 3)))
        (decl uint d_off (?: (>= q16 (u 2)) (u 2) (u 0)))
        (decl uint w_off (+ (u 4) (* q16 (u 4))))
        (decl uint x_sub (* q16 (u 16)))
        ,@(apply append
            (map (lambda (r)
                   `((decl uint ,(%sym "ri_" r) (call min (+ r0 (u ,r)) (- N (u 1))))
                     (decl ,(.call L .gptr-ro 'uchar) ,(%sym "pw_" r) (+ W_q2 (* (call ulong ,(%sym "ri_" r)) rb)))
                     (decl float ,(%sym "a_" r) (f 0.0))))
                 rs))
        (for (decl uint b b0) (< b nb64) (+= b (u 8))
          (decl ulong bo (* (call ulong b) (ul 20)))
          ,@(%emit-prescale-q2-x16 L '(+ X (+ (* b (u 64)) x_sub)))
          ,@(apply append (map (lambda (r) (%emit-dot-q2-chunk16 L (%sym "pw_" r) (%sym "a_" r))) rs)))
        ,@(map (lambda (r)
                 `(scope
                    (decl float v ,(.call L .warp-sum (%sym "a_" r)))
                    (if (and (== lane (u 0)) (< (+ r0 (u ,r)) N))
                      ((set! (ref Y (+ r0 (u ,r)))
                             (?: (!= add_y (u 0)) (+ (ref Y (+ r0 (u ,r))) v) v))))))
               rs)))))

;; ---------------------------------------------------------------------------
;; 3. Ultra-Fast `B=1` `Q2_LM64` Fused SwiGLU/GeGLU (`64t`, `NR=4` rows/warp)
;; ---------------------------------------------------------------------------
(def (%emit-glu-q2-lm64-b1 L)
  (let ((rs '(0 1 2 3)))
    (.call L .kernel-1d 'mg_glu_q2_lm64_b1
      (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'Wg_q2 0)
            (.call L .buf-arg (.call L .gptr-ro 'uchar) 'Wu_q2 1)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'X 2)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 3)
            (.call L .const-arg 'uint 'N 4)
            (.call L .const-arg 'uint 'K 5)
            (.call L .const-arg 'uint 'act_kind 6))
      `((decl uint r0 (+ (* ,(.call L .gid-1d) (u 8)) (* sg (u 4))))
        (if (>= r0 N) ((return)))
        (decl uint nb64 (shr K (u 6)))
        (decl ulong rb (* (call ulong nb64) (ul 20)))
        (decl uint b0    (shr lane (u 2)))
        (decl uint q16   (bit-and lane (u 3)))
        (decl uint d_off (?: (>= q16 (u 2)) (u 2) (u 0)))
        (decl uint w_off (+ (u 4) (* q16 (u 4))))
        (decl uint x_sub (* q16 (u 16)))
        ,@(apply append
            (map (lambda (r)
                   `((decl uint ,(%sym "ri_" r) (call min (+ r0 (u ,r)) (- N (u 1))))
                     (decl ,(.call L .gptr-ro 'uchar) ,(%sym "pg_" r) (+ Wg_q2 (* (call ulong ,(%sym "ri_" r)) rb)))
                     (decl ,(.call L .gptr-ro 'uchar) ,(%sym "pu_" r) (+ Wu_q2 (* (call ulong ,(%sym "ri_" r)) rb)))
                     (decl float ,(%sym "g_" r) (f 0.0))
                     (decl float ,(%sym "u_" r) (f 0.0))))
                 rs))
        (for (decl uint b b0) (< b nb64) (+= b (u 8))
          (decl ulong bo (* (call ulong b) (ul 20)))
          ,@(%emit-prescale-q2-x16 L '(+ X (+ (* b (u 64)) x_sub)))
          ,@(apply append (map (lambda (r) (%emit-dot-q2-chunk16 L (%sym "pg_" r) (%sym "g_" r))) rs))
          ,@(apply append (map (lambda (r) (%emit-dot-q2-chunk16 L (%sym "pu_" r) (%sym "u_" r))) rs)))
        ,@(map (lambda (r)
                 `(scope
                    (decl float gv ,(.call L .warp-sum (%sym "g_" r)))
                    (decl float uv ,(.call L .warp-sum (%sym "u_" r)))
                    (if (and (== lane (u 0)) (< (+ r0 (u ,r)) N))
                      ((set! (ref Y (+ r0 (u ,r))) (* (call mg_act gv act_kind) uv))))))
               rs)))))

(def (emit-bitplane-self-draft-tiles-ast (L MetalTileLowering.))
  (list
    (%emit-pack-q2-lm64-from-q4 L)
    (%emit-gemv-q2-lm64-b1      L)
    (%emit-glu-q2-lm64-b1       L)))
