;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native POO + `kernel/tile-lang/syntax.ss` 5-Backend Portable Zero-Shift Compressed-Weight
;;; Hoisted & Narrow-BN Coalesced MMA Quant-Tile Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles.ss`).
;;;
;;; Silicon Physics Basis:
;;;   1. Two-Lane Zero-Shift Hoisted GEMV (`M in {1, 2, 4}`, `64t`/`128t`, 0-ULP FP32):
;;;      - Each lane reads 8 contiguous bytes (`16` nibbles = `1/2` Q4_0 block),
;;;        giving `16` contiguous blocks (`288B`) per warp (100% 128B coalescing).
;;;      - Hoists compressed `(half d, ushort q0..q3)` (`2.5` regs/row) and streams
;;;        exact power-of-2 pre-scaled FP32 `X[m]` `(1, 2^-4, 2^-8, 2^-12)` so
;;;        ALL `M in {1, 2, 4}` need ZERO right-shifts and ZERO SRAM barriers!
;;;   2. Coalesced Narrow-BN MMA (`BN=32, BK=128` @ `M=8` / `BN=32, BK=64` @ `M=16`).
;;;   3. High-Occupancy `B=1` Hoisted-Scale `Q4_K` MoE Down (`64t`, `NR=2`, `512` TGs).
;;;   4. High-Occupancy Coalesced FP32 Narrow-N `B=1` GEMV (`1` row/TG, `128t`).
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats)

(export
  Q4ZeroShiftLinearOp.
  Q4ZeroShiftGluOp.
  Q4ZeroShiftLmHeadOp.
  Q4NarrowBnLinearOp.
  Q4NarrowBnGluOp.
  Q4KHoistedLinearOp.
  Q4KHoistedGluOp.
  Q4KHoistedMoeDownOp.
  NarrowF32GemvOp.
  +zero-shift-hoisted-ast-catalog+
  +cbn-verify-op-catalog+
  emit-zero-shift-hoisted-tiles-ast)

(def +cbn-s64+  68)
(def +cbn-s128+ 132)

(def (%sum4 v) `(+ (+ (field ,v x) (field ,v y)) (+ (field ,v z) (field ,v w))))
(def (%sum4-pair a b) `(+ ,(%sum4 a) ,(%sum4 b)))

;;; =========================================================================
;;; 1. Reusable `kernel/tile-lang/syntax.ss` Building Blocks (Zero Raw `.call L`)
;;; =========================================================================

;; Hoist compressed `(half d, ushort q0..q3)` for rows `0..NR-1`.
(def (%emit-hoist-q4-rows L pfx row-ptrs nr)
  (tile-ir-stmts L
    (for-unroll (r (%iota nr))
      (decl (gptr-ro uchar) ,(%sym "bp_" pfx r) (+ ,(vector-ref row-ptrs r) bo))
      (decl half ,(%sym "hd_" pfx r) (ld-f16-raw ,(%sym "bp_" pfx r)))
      (decl (gptr-ro ushort) ,(%sym "qp_" pfx r) (cast-ro ushort (+ (+ ,(%sym "bp_" pfx r) (u 2)) off)))
      (decl ushort ,(%sym "q0_" pfx r) (ref ,(%sym "qp_" pfx r) (int 0)))
      (decl ushort ,(%sym "q1_" pfx r) (ref ,(%sym "qp_" pfx r) (int 1)))
      (decl ushort ,(%sym "q2_" pfx r) (ref ,(%sym "qp_" pfx r) (int 2)))
      (decl ushort ,(%sym "q3_" pfx r) (ref ,(%sym "qp_" pfx r) (int 3))))))

;; Pre-scale 16 FP32 `X` elements (`xp + [0..7, 16..23]`) with exact powers of 2
;; `(1, 2^-4, 2^-8, 2^-12)` so nibbles need ZERO right-shifts in `0-ULP` FP32.
(def (%emit-prescale-x-f32 L xp)
  (tile-ir-stmts L
    (decl float4 x0 (ld-ro float4 ,xp))
    (decl float4 x1 (ld-ro float4 (+ ,xp (u 4))))
    (decl float4 x2 (ld-ro float4 (+ ,xp (u 16))))
    (decl float4 x3 (ld-ro float4 (+ ,xp (u 20))))
    (decl float xs (* (neg (f 8.0)) (+ (+ ,(%sum4-pair 'x0 'x1) ,(%sum4-pair 'x2 'x3)))))
    (decl float4 y0 (call float4 (field x0 x) (* (field x2 x) (f 0.0625))
                                 (* (field x0 y) (f 0.00390625)) (* (field x2 y) (f 0.000244140625))))
    (decl float4 y1 (call float4 (field x0 z) (* (field x2 z) (f 0.0625))
                                 (* (field x0 w) (f 0.00390625)) (* (field x2 w) (f 0.000244140625))))
    (decl float4 y2 (call float4 (field x1 x) (* (field x3 x) (f 0.0625))
                                 (* (field x1 y) (f 0.00390625)) (* (field x3 y) (f 0.000244140625))))
    (decl float4 y3 (call float4 (field x1 z) (* (field x3 z) (f 0.0625))
                                 (* (field x1 w) (f 0.00390625)) (* (field x3 w) (f 0.000244140625))))))

;; Dot hoisted compressed Q4_0 row `(pfx, r)` against pre-scaled FP32 `y0..y3, xs`.
(def (%emit-dot-q4-f32 L pfx r acc-sym)
  (let ((q0 (%sym "q0_" pfx r)) (q1 (%sym "q1_" pfx r))
        (q2 (%sym "q2_" pfx r)) (q3 (%sym "q3_" pfx r))
        (hd (%sym "hd_" pfx r)))
    (tile-ir-stmts L
      (+= ,acc-sym
          (* (f16->f32 ,hd)
             (+ (+ (+ (dot (call float4 (bit-and ,q0 (u 15)) (bit-and ,q0 (u 240))
                                        (bit-and ,q0 (u 3840)) (bit-and ,q0 (u 61440))) y0)
                      (dot (call float4 (bit-and ,q1 (u 15)) (bit-and ,q1 (u 240))
                                        (bit-and ,q1 (u 3840)) (bit-and ,q1 (u 61440))) y1))
                   (+ (dot (call float4 (bit-and ,q2 (u 15)) (bit-and ,q2 (u 240))
                                        (bit-and ,q2 (u 3840)) (bit-and ,q2 (u 61440))) y2)
                      (dot (call float4 (bit-and ,q3 (u 15)) (bit-and ,q3 (u 240))
                                        (bit-and ,q3 (u 3840)) (bit-and ,q3 (u 61440))) y3)))
                xs))))))

;; Hoist & dequantize `Q4_0` rows `0..NR-1` ONCE into `4 x half4` via IEEE-754 FP16
;; magic-bias `0x64006400` (`u32-as-f16x2`, ZERO scalar `ushort->half` casts!).
(def (%emit-hoist-deq-q4-f16 L pfx row-ptrs nr)
  (let* ((h10 (%sym "h1032_" pfx))
         (h06 (%sym "h0625_" pfx))
         (h72 (%sym "h72_" pfx))
         (lo2 (lambda (u hd)
                `(* (- ,(.call L .u32-as-f16x2
                          `(bit-or (bit-or (bit-and ,u (u 15))
                                           (shl (bit-and ,u (u 3840)) (u 8)))
                                   (u 1677747200)))
                       ,h10) ,hd)))
         (hi2 (lambda (u hd)
                `(* (- (* ,(.call L .u32-as-f16x2
                             `(bit-or (bit-or (bit-and ,u (u 240))
                                              (shl (bit-and ,u (u 61440)) (u 8)))
                                      (u 1677747200)))
                          ,h06) ,h72) ,hd))))
    (tile-ir-stmts L
      (decl half2 ,h10 (call half2 (f16-lit 1032.0)))
      (decl half2 ,h06 (call half2 (f16-lit 0.0625)))
      (decl half2 ,h72 (call half2 (f16-lit 72.0)))
      (for-unroll (r (%iota nr))
        (decl (gptr-ro uchar) ,(%sym "bp_" pfx r) (+ ,(vector-ref row-ptrs r) bo))
        (decl half2 ,(%sym "hd_" pfx r) (call half2 (ld-f16-raw ,(%sym "bp_" pfx r))))
        (decl (gptr-ro ushort) ,(%sym "qp_" pfx r) (cast-ro ushort (+ (+ ,(%sym "bp_" pfx r) (u 2)) off)))
        (decl uint ,(%sym "q0_" pfx r) (call uint (ref ,(%sym "qp_" pfx r) (int 0))))
        (decl uint ,(%sym "q1_" pfx r) (call uint (ref ,(%sym "qp_" pfx r) (int 1))))
        (decl uint ,(%sym "q2_" pfx r) (call uint (ref ,(%sym "qp_" pfx r) (int 2))))
        (decl uint ,(%sym "q3_" pfx r) (call uint (ref ,(%sym "qp_" pfx r) (int 3))))
        (decl half4 ,(%sym "w0_" pfx r) (call half4 ,(lo2 (%sym "q0_" pfx r) (%sym "hd_" pfx r)) ,(lo2 (%sym "q1_" pfx r) (%sym "hd_" pfx r))))
        (decl half4 ,(%sym "w1_" pfx r) (call half4 ,(lo2 (%sym "q2_" pfx r) (%sym "hd_" pfx r)) ,(lo2 (%sym "q3_" pfx r) (%sym "hd_" pfx r))))
        (decl half4 ,(%sym "w2_" pfx r) (call half4 ,(hi2 (%sym "q0_" pfx r) (%sym "hd_" pfx r)) ,(hi2 (%sym "q1_" pfx r) (%sym "hd_" pfx r))))
        (decl half4 ,(%sym "w3_" pfx r) (call half4 ,(hi2 (%sym "q2_" pfx r) (%sym "hd_" pfx r)) ,(hi2 (%sym "q3_" pfx r) (%sym "hd_" pfx r))))))))

(def (%emit-load-x-f16 L xp)
  (tile-ir-stmts L
    (decl half4 x0 (f32x4->f16x4 (ld-ro float4 ,xp)))
    (decl half4 x1 (f32x4->f16x4 (ld-ro float4 (+ ,xp (u 4)))))
    (decl half4 x2 (f32x4->f16x4 (ld-ro float4 (+ ,xp (u 16)))))
    (decl half4 x3 (f32x4->f16x4 (ld-ro float4 (+ ,xp (u 20)))))))

(def (%emit-dot-deq-q4-f16 L pfx r acc-sym)
  (tile-ir-stmts L
    (scope
      (decl half4 s (+ (+ (* ,(%sym "w0_" pfx r) x0) (* ,(%sym "w1_" pfx r) x1))
                       (+ (* ,(%sym "w2_" pfx r) x2) (* ,(%sym "w3_" pfx r) x3))))
      (+= ,acc-sym (f16->f32 (+ (+ (field s x) (field s y)) (+ (field s z) (field s w))))))))

;; Complete K-loop for `M` batch slots x `NR` hoisted rows (`half-dot?` chooses FP16-hoist vs 0-ULP FP32).
(def (%emit-zshift-kloop L nr M xp-vec rp-vec acc-pfx half-dot?)
  (tile-ir-stmts L
    (for (decl uint b blk0) (< b nb) (+= b (u 16))
      (decl ulong bo (* (call ulong b) (ul 18)))
      (splice (if half-dot?
                (%emit-hoist-deq-q4-f16 L acc-pfx rp-vec nr)
                (%emit-hoist-q4-rows L acc-pfx rp-vec nr)))
      (decl uint kb (+ (* b (u 32)) off))
      (for-unroll (m (%iota M))
        (scope
          (splice ((if half-dot? %emit-load-x-f16 %emit-prescale-x-f32)
                   L `(+ ,(vector-ref xp-vec m) kb)))
          (for-unroll (r (%iota nr))
            (splice ((if half-dot? %emit-dot-deq-q4-f16 %emit-dot-q4-f32)
                     L acc-pfx r (%sym acc-pfx r "_" m)))))))))

;; Dequantize 1 full `Q4_0` block (32 elems) into `dst[0..31]` via IEEE-754 FP16
;; magic-bias `0x64006400` (`u32-as-f16x2`, ZERO scalar `ushort->half` casts!).
(def (%emit-deq-q4-full-blk L bp-expr dst-expr)
  (let ((lo2 (lambda (u)
               `(* (- ,(.call L .u32-as-f16x2
                         `(bit-or (bit-or (bit-and ,u (u 15))
                                          (shl (bit-and ,u (u 3840)) (u 8)))
                                  (u 1677747200)))
                      h1032) hd)))
        (hi2 (lambda (u)
               `(* (- (* ,(.call L .u32-as-f16x2
                            `(bit-or (bit-or (bit-and ,u (u 240))
                                             (shl (bit-and ,u (u 61440)) (u 8)))
                                     (u 1677747200)))
                         h0625) h72) hd))))
    (tile-ir-stmts L
      (decl (gptr-ro uchar) bp ,bp-expr)
      (decl half2 hd (call half2 (ld-f16-raw bp)))
      (decl half2 h1032 (call half2 (f16-lit 1032.0)))
      (decl half2 h0625 (call half2 (f16-lit 0.0625)))
      (decl half2 h72   (call half2 (f16-lit 72.0)))
      (decl (gptr-ro ushort) qp (cast-ro ushort (+ bp (u 2))))
      (for-unroll (j '(0 1 2 3))
        (scope
          (decl uint q0 (call uint (ref qp (int ,(* j 2)))))
          (decl uint q1 (call uint (ref qp (int ,(+ (* j 2) 1)))))
          (st-local half4 (+ ,dst-expr (u ,(* j 4)))         (call half4 ,(lo2 'q0) ,(lo2 'q1)))
          (st-local half4 (+ ,dst-expr (u ,(+ (* j 4) 16)))  (call half4 ,(hi2 'q0) ,(hi2 'q1))))))))

;; Hoisted-scale `Q4_K` 64-weight row dot (32-bit aligned `uint4` scale header).
(def (%emit-q4k-row-dot-hoisted L hd-sym q-sym acc-sym)
  (tile-ir-stmts L
    (scope
      (decl float d  (u16-as-f16 (call ushort (bit-and (field ,hd-sym x) (u 65535)))))
      (decl float dm (u16-as-f16 (call ushort (shr (field ,hd-sym x) (u 16)))))
      (decl uint sw0 (field ,hd-sym y))
      (decl uint sw1 (field ,hd-sym z))
      (decl uint sw2 (field ,hd-sym w))
      (decl uint sw (?: (< pair (u 2))
                        (bit-and sw0 (u 1061109567))
                        (bit-or (bit-and sw2 (u 252645135)) (bit-and (shr sw0 (u 2)) (u 808464432)))))
      (decl uint mw (?: (< pair (u 2))
                        (bit-and sw1 (u 1061109567))
                        (bit-or (bit-and (shr sw2 (u 4)) (u 252645135)) (bit-and (shr sw1 (u 2)) (u 808464432)))))
      (decl uint s16 (shr sw sh_p))
      (decl uint m16 (shr mw sh_p))
      (decl float4 lo (call float4 (bit-and ,q-sym (u 15)) (bit-and (shr ,q-sym (u 8)) (u 15))
                                   (bit-and (shr ,q-sym (u 16)) (u 15)) (bit-and (shr ,q-sym (u 24)) (u 15))))
      (decl float4 hi (call float4 (bit-and (shr ,q-sym (u 4)) (u 15)) (bit-and (shr ,q-sym (u 12)) (u 15))
                                   (bit-and (shr ,q-sym (u 20)) (u 15)) (shr ,q-sym (u 28))))
      (+= ,acc-sym (+ (- (* (* d  (call float (bit-and s16 (u 255)))) (dot lo x0))
                         (* (* dm (call float (bit-and m16 (u 255)))) s0))
                      (- (* (* d  (call float (bit-and (shr s16 (u 8)) (u 255)))) (dot hi x1))
                         (* (* dm (call float (bit-and (shr m16 (u 8)) (u 255)))) s1)))))))

;;; =========================================================================
;;; 2. Native POO Prototype Lattice for Zero-Shift, Narrow-BN, Q4_K MoE, FP32
;;; =========================================================================

(.def (Q4ZeroShiftLinearOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'linear dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm"
  bm: 1 nr: 2 warps: 2 half-dot?: #f
  bn: (fx* (.@ self warps) (.@ self nr))
  .emit-ast:
    (lambda (L)
      (let* ((M   (.@ self bm))
             (NR  (.@ self nr))
             (hd? (.@ self half-dot?))
             (rtg (fx* (.@ self warps) NR))
             (rs  (%iota NR)) (ms (%iota M))
             (nm  (%sym "mg_qmm_zshift_q4_0_m" M))
             (xp  (list->vector (map (lambda (m) (%sym "xm_" m)) ms)))
             (rp  (list->vector (map (lambda (r) (%sym "pr_" r)) rs))))
        (tile-kernel-1d L nm
          ((ro uchar W 0) (ro float X 1) (rw float Y 2)
           (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
          (decl uint r0 (+ (* (gid-1d) (u ,rtg)) (* sg (u ,NR))))
          (if (>= r0 N) ((return)))
          (decl uint nb (shr K (int 5)))
          (decl ulong rb (* (call ulong nb) (ul 18)))
          (decl uint blk0 (shr lane (int 1)))
          (decl uint off  (* (bit-and lane (u 1)) (u 8)))
          (for-unroll (m ms)
            (decl (gptr-ro float) ,(vector-ref xp m)
              (+ X (* (call ulong (call min (u ,m) (- B (u 1)))) (call ulong K)))))
          (for-unroll (r rs)
            (decl (gptr-ro uchar) ,(vector-ref rp r)
              (+ W (* (call ulong (call min (+ r0 (u ,r)) (- N (u 1)))) rb))))
          (for-unroll (r rs)
            (for-unroll (m ms)
              (decl float ,(%sym "a" r "_" m) (f 0.0))))
          (splice (%emit-zshift-kloop L NR M xp rp "a" hd?))
          (for-unroll (m ms)
            (if-compile (= m 0)
              ((for-unroll (r rs)
                 (scope
                   (decl float sv (warp-sum ,(%sym "a" r "_" m)))
                   (if (and (== lane (u 0)) (< (+ r0 (u ,r)) N))
                     ((decl ulong yi (+ (* (ul ,m) (call ulong N)) (call ulong (+ r0 (u ,r)))))
                      (set! (ref Y yi) (?: add_y (+ (ref Y yi) sv) sv)))))))
              ((if (< (u ,m) B)
                 ((for-unroll (r rs)
                    (scope
                      (decl float sv (warp-sum ,(%sym "a" r "_" m)))
                      (if (and (== lane (u 0)) (< (+ r0 (u ,r)) N))
                        ((decl ulong yi (+ (* (ul ,m) (call ulong N)) (call ulong (+ r0 (u ,r)))))
                         (set! (ref Y yi) (?: add_y (+ (ref Y yi) sv) sv)))))))))))))))

(.def (Q4ZeroShiftGluOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_glu"
  bm: 1 nr: 2 warps: 2 half-dot?: #f
  bn: (fx* (.@ self warps) (.@ self nr))
  .emit-ast:
    (lambda (L)
      (let* ((M   (.@ self bm))
             (NR  (.@ self nr))
             (hd? (.@ self half-dot?))
             (rtg (fx* (.@ self warps) NR))
             (rs  (%iota NR)) (ms (%iota M))
             (nm  (%sym "mg_glu_zshift_q4_0_m" M))
             (xp  (list->vector (map (lambda (m) (%sym "xm_" m)) ms)))
             (gp  (list->vector (map (lambda (r) (%sym "pg_" r)) rs)))
             (up  (list->vector (map (lambda (r) (%sym "pu_" r)) rs))))
        (tile-kernel-1d L nm
          ((ro uchar Wg 0) (ro uchar Wu 1) (ro float X 2) (rw float Y 3)
           (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
          (decl uint r0 (+ (* (gid-1d) (u ,rtg)) (* sg (u ,NR))))
          (if (>= r0 N) ((return)))
          (decl uint nb (shr K (int 5)))
          (decl ulong rb (* (call ulong nb) (ul 18)))
          (decl uint blk0 (shr lane (int 1)))
          (decl uint off  (* (bit-and lane (u 1)) (u 8)))
          (for-unroll (m ms)
            (decl (gptr-ro float) ,(vector-ref xp m)
              (+ X (* (call ulong (call min (u ,m) (- B (u 1)))) (call ulong K)))))
          (for-unroll (r rs)
            (decl uint ,(%sym "ri_" r) (call min (+ r0 (u ,r)) (- N (u 1))))
            (decl (gptr-ro uchar) ,(vector-ref gp r) (+ Wg (* (call ulong ,(%sym "ri_" r)) rb)))
            (decl (gptr-ro uchar) ,(vector-ref up r) (+ Wu (* (call ulong ,(%sym "ri_" r)) rb))))
          (for-unroll (r rs)
            (for-unroll (m ms)
              (decl float ,(%sym "g" r "_" m) (f 0.0))
              (decl float ,(%sym "u" r "_" m) (f 0.0))))
          (for (decl uint b blk0) (< b nb) (+= b (u 16))
            (decl ulong bo (* (call ulong b) (ul 18)))
            (splice (if hd? (%emit-hoist-deq-q4-f16 L "g" gp NR) (%emit-hoist-q4-rows L "g" gp NR)))
            (splice (if hd? (%emit-hoist-deq-q4-f16 L "u" up NR) (%emit-hoist-q4-rows L "u" up NR)))
            (decl uint kb (+ (* b (u 32)) off))
            (for-unroll (m ms)
              (scope
                (splice ((if hd? %emit-load-x-f16 %emit-prescale-x-f32) L `(+ ,(vector-ref xp m) kb)))
                (for-unroll (r rs) (splice ((if hd? %emit-dot-deq-q4-f16 %emit-dot-q4-f32) L "g" r (%sym "g" r "_" m))))
                (for-unroll (r rs) (splice ((if hd? %emit-dot-deq-q4-f16 %emit-dot-q4-f32) L "u" r (%sym "u" r "_" m)))))))
          (for-unroll (m ms)
            (if-compile (= m 0)
              ((for-unroll (r rs)
                 (scope
                   (decl float gv (warp-sum ,(%sym "g" r "_" m)))
                   (decl float uv (warp-sum ,(%sym "u" r "_" m)))
                   (if (and (== lane (u 0)) (< (+ r0 (u ,r)) N))
                     ((set! (ref Y (+ (* (ul ,m) (call ulong N)) (call ulong (+ r0 (u ,r)))))
                            (* (call mg_act gv act_kind) uv)))))))
              ((if (< (u ,m) B)
                 ((for-unroll (r rs)
                    (scope
                      (decl float gv (warp-sum ,(%sym "g" r "_" m)))
                      (decl float uv (warp-sum ,(%sym "u" r "_" m)))
                      (if (and (== lane (u 0)) (< (+ r0 (u ,r)) N))
                        ((set! (ref Y (+ (* (ul ,m) (call ulong N)) (call ulong (+ r0 (u ,r)))))
                               (* (call mg_act gv act_kind) uv)))))))))))))))

(def (%emit-lmhead-m-reduce L m rs warps)
  (let ((core (tile-ir-stmts L
                (decl float bv (neg (f 1e+30)))
                (decl uint  bi (u 0))
                (for-unroll (r rs)
                  (scope
                    (decl float lv (warp-sum ,(%sym "a" r "_" m)))
                    (if (and (== lane (u 0)) (< (+ r0 (u ,r)) V))
                      ((if (> softcap (f 0.0))
                         ((set! lv (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0)))))))
                       (if (> lv bv) ((set! bv lv) (set! bi (+ r0 (u ,r)))))))))
                (if (== lane (u 0)) ((set! (ref sv sg) bv) (set! (ref si sg) bi)))
                (barrier)
                (if (and (== sg (u 0)) (== lane (u 0)))
                  ((decl float mbv (ref sv (int 0)))
                   (decl uint  mbi (ref si (int 0)))
                   (for (decl uint w (u 1)) (< w (u ,warps)) (++ w)
                     (if (> (ref sv w) mbv) ((set! mbv (ref sv w)) (set! mbi (ref si w)))))
                   (set! (ref blk_val (+ (* (u ,m) n_blks) (gid-1d))) mbv)
                   (set! (ref blk_idx (+ (* (u ,m) n_blks) (gid-1d))) mbi)))
                (barrier))))
    (if (= m 0)
      (tile-ir-stmts L (scope (splice core)))
      (tile-ir-stmts L (if (< (u ,m) B) ((splice core)))))))

(.def (Q4ZeroShiftLmHeadOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'lm-head dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_lmhead"
  bm: 1 nr: 4 warps: 2 half-dot?: #f
  bn: (fx* (.@ self warps) (.@ self nr))
  .emit-ast:
    (lambda (L)
      (let* ((M     (.@ self bm))
             (NR    (.@ self nr))
             (hd?   (.@ self half-dot?))
             (warps (.@ self warps))
             (rtg   (fx* warps NR))
             (rs    (%iota NR)) (ms (%iota M))
             (nm    (%sym "mg_lmhead_zshift_q4_0_m" M))
             (xp    (list->vector (map (lambda (m) (%sym "xm_" m)) ms)))
             (rp    (list->vector (map (lambda (r) (%sym "pr_" r)) rs))))
        (tile-kernel-1d L nm
          ((ro uchar W 0) (ro float X 1) (rw float blk_val 2) (rw uint blk_idx 3)
           (const uint V 4) (const uint H 5) (const uint B 6) (const float softcap 7) (const uint n_blks 8))
          (decl uint r0 (+ (* (gid-1d) (u ,rtg)) (* sg (u ,NR))))
          (local-array float sv warps)
          (local-array uint  si warps)
          (decl uint nb (shr H (int 5)))
          (decl ulong rb (* (call ulong nb) (ul 18)))
          (decl uint blk0 (shr lane (int 1)))
          (decl uint off  (* (bit-and lane (u 1)) (u 8)))
          (for-unroll (m ms)
            (decl (gptr-ro float) ,(vector-ref xp m)
              (+ X (* (call ulong (call min (u ,m) (- B (u 1)))) (call ulong H)))))
          (for-unroll (r rs)
            (decl (gptr-ro uchar) ,(vector-ref rp r)
              (+ W (* (call ulong (call min (+ r0 (u ,r)) (- V (u 1)))) rb))))
          (for-unroll (r rs)
            (for-unroll (m ms)
              (decl float ,(%sym "a" r "_" m) (f 0.0))))
          (if (< r0 V) ((splice (%emit-zshift-kloop L NR M xp rp "a" hd?))))
          (for-unroll (m ms)
            (splice (%emit-lmhead-m-reduce L m rs warps)))))))

(.def (Q4NarrowBnLinearOp. self [TileOpBase.])
  op-family: 'coalesced-narrow-bn-mma feature-name: 'coalesced-narrow-bn-mma
  tile-family: 'coalesced-narrow-mma op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 128 bank-pad: 4 warps: 4 min-batch: 5 max-batch: 8
  operand-a-reuse: 2
  pso-name: (string-append "mg_qmm_cbn_m" (number->string (.@ self bm))
                           (if (eq? (.@ self accum-prec) 'fp16-high-throughput) "_f16" "")
                           "_q4_0")
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (f16? (eq? (.@ self accum-prec) 'fp16-high-throughput))
             (sk   (if m16? +cbn-s64+ +cbn-s128+))
             (bk   (if m16? 64 128))
             (ntg  (if m16? 256 128))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W 0) (ro float X 1) (rw float Y 2)
           (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
          (decl uint n0 (* (gid-x) (u 32)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0)))
          (decl uint nb (shr K (int 5)))
          (local-array half sA (* BM sk))
          (local-array half sB (* 32 sk))
          (mma-acc-typed f16? c0)
          (decl uint sg_m ,(if m16? '(* (shr sg (int 2)) (u 8)) '(u 0)))
          (decl uint sg_n ,(if m16? '(* (bit-and sg (u 3)) (u 8)) '(* sg (u 8))))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (* (bit-and tid (u 15)) (u ,(if m16? 4 8))))
          (decl uint b_r (shr tid (int ,(if m16? 3 2))))
          (decl uint b_blk ,(if m16? '(bit-and (shr tid (int 2)) (u 1)) '(bit-and tid (u 3))))
          (when-compile m16?
            (decl uint boff (* (bit-and tid (u 3)) (u 4)))
            (decl uint ksub (+ (* b_blk (u 32)) boff)))
          (decl uint row_idx (+ n0 b_r))
          (decl bool row_ok (< row_idx N))
          (decl (gptr-ro uchar) wp (+ W (* (* (call ulong (call min row_idx (- N (u 1)))) (call ulong nb)) (ul 18))))
          (when-compile (not m16?)
            (decl (lptr-rw half) sb_dst (+ sB (+ (* b_r (u ,sk)) (* b_blk (u 32))))))
          (for (decl uint k0 (u 0)) (< k0 K) (+= k0 (u ,bk))
            (if-compile m16?
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((st-local half4 (+ sA (+ (* a_r (u ,sk)) a_c))
                    (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
                 ((st-local half4 (+ sA (+ (* a_r (u ,sk)) a_c)) (call half4 (f16-lit 0.0)))))
               (if (and row_ok (< (+ (shr k0 (int 5)) b_blk) nb))
                 ((decl (gptr-ro uchar) bp (+ wp (* (call ulong (+ (shr k0 (int 5)) b_blk)) (ul 18))))
                  (decl half d (ld-f16-raw bp))
                  (decl half m (* (f16-lit -8.0) d))
                  (decl ushort q0 (ld-ro ushort (+ (+ bp (u 2)) boff)))
                  (decl ushort q1 (ld-ro ushort (+ (+ bp (u 4)) boff)))
                  (st-local half4 (+ sB (+ (* b_r (u ,sk)) ksub))
                    (+ (* (call half4 (call half (bit-and q0 (u 15))) (call half (bit-and (shr q0 (u 8)) (u 15)))
                                      (call half (bit-and q1 (u 15))) (call half (bit-and (shr q1 (u 8)) (u 15)))) d) m))
                  (st-local half4 (+ sB (+ (+ (* b_r (u ,sk)) ksub) (u 16)))
                    (+ (* (call half4 (call half (bit-and (shr q0 (u 4)) (u 15))) (call half (shr q0 (u 12)))
                                      (call half (bit-and (shr q1 (u 4)) (u 15))) (call half (shr q1 (u 12)))) d) m)))
                 ((st-local half4 (+ sB (+ (* b_r (u ,sk)) ksub)) (call half4 (f16-lit 0.0)))
                  (st-local half4 (+ sB (+ (+ (* b_r (u ,sk)) ksub) (u 16))) (call half4 (f16-lit 0.0))))))
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((decl (gptr-ro float) xp (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c)))
                  (st-local half4 (+ sA (+ (* a_r (u ,sk)) a_c)) (f32x4->f16x4 (ld-ro float4 xp)))
                  (st-local half4 (+ sA (+ (+ (* a_r (u ,sk)) a_c) (u 4))) (f32x4->f16x4 (ld-ro float4 (+ xp (u 4))))))
                 ((st-local half4 (+ sA (+ (* a_r (u ,sk)) a_c)) (call half4 (f16-lit 0.0)))
                  (st-local half4 (+ sA (+ (+ (* a_r (u ,sk)) a_c) (u 4))) (call half4 (f16-lit 0.0)))))
               (if (and row_ok (< (+ (shr k0 (int 5)) b_blk) nb))
                 ((splice (%emit-deq-q4-full-blk L '(+ wp (* (call ulong (+ (shr k0 (int 5)) b_blk)) (ul 18))) 'sb_dst)))
                 ((for (decl uint j (u 0)) (< j (u 8)) (++ j)
                    (st-local half4 (+ sb_dst (* j (u 4))) (call half4 (f16-lit 0.0))))))))
            (barrier)
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u ,bk)) (+= kk (u 8))
              (mma-frag ma) (mma-frag mb)
              (mma-load ma sA sk kk sg_m #f)
              (mma-load mb sB sk kk sg_n #t)
              (mma-mulacc c0 ma mb))
            (barrier))
          (if-compile f16?
            ((mma-store c0 sB 32 sg_n sg_m)
             (barrier)
             (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u ,ntg))
               (decl uint r (shr i (int 5)))
               (decl uint c (bit-and i (u 31)))
               (if (< (+ n0 c) N)
                 ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                  (decl float v (f16->f32 (ref sB i)))
                  (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) v) v))))))
            ((decl (lptr-rw float) sC (lcast float sB))
             (mma-store c0 sC 32 sg_n sg_m)
             (barrier)
             (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u ,ntg))
               (decl uint r (shr i (int 5)))
               (decl uint c (bit-and i (u 31)))
               (if (< (+ n0 c) N)
                 ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                  (decl float v (ref sC i))
                  (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) v) v)))))))))))

(.def (Q4NarrowBnGluOp. self [TileOpBase.])
  op-family: 'coalesced-narrow-bn-mma feature-name: 'coalesced-narrow-bn-mma
  tile-family: 'coalesced-narrow-mma op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 5 max-batch: 8
  operand-a-reuse: 2
  pso-name: (string-append "mg_glu_cbn_m" (number->string (.@ self bm))
                           (if (eq? (.@ self accum-prec) 'fp16-high-throughput) "_f16" "")
                           "_q4_0")
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (f16? (eq? (.@ self accum-prec) 'fp16-high-throughput))
             (ntg  (if m16? 256 128))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar Wg 0) (ro uchar Wu 1) (ro float X 2) (rw float Y 3)
           (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
          (decl uint n0 (* (gid-x) (u 32)))
          (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0)))
          (decl uint nb (shr K (int 5)))
          (local-array half sA  (* BM +cbn-s64+))
          (local-array half sBg (* 32 +cbn-s64+))
          (local-array half sBu (* 32 +cbn-s64+))
          (mma-acc-typed f16? cg) (mma-acc-typed f16? cu)
          (decl uint sg_m ,(if m16? '(* (shr sg (int 2)) (u 8)) '(u 0)))
          (decl uint sg_n ,(if m16? '(* (bit-and sg (u 3)) (u 8)) '(* sg (u 8))))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (* (bit-and tid (u 15)) (u 4)))
          (decl uint is_u (shr tid (int ,(if m16? 7 6))))
          (decl uint ltid (bit-and tid (u ,(if m16? 127 63))))
          (decl uint b_r (shr ltid (int ,(if m16? 2 1))))
          (decl uint b_blk ,(if m16? '(bit-and (shr ltid (int 1)) (u 1)) '(bit-and ltid (u 1))))
          (when-compile m16?
            (decl uint b_h (bit-and ltid (u 1)))
            (decl uint boff (* b_h (u 8)))
            (decl uint ksub (+ (* b_blk (u 32)) boff)))
          (decl uint row_idx (+ n0 b_r))
          (decl bool row_ok (< row_idx N))
          (decl (gptr-ro uchar) wp (+ (?: (!= is_u (u 0)) Wu Wg)
                                      (* (* (call ulong (call min row_idx (- N (u 1)))) (call ulong nb)) (ul 18))))
          (decl (lptr-rw half) sb_row (+ (?: (!= is_u (u 0)) sBu sBg) (* b_r (u ,+cbn-s64+))))
          (for (decl uint k0 (u 0)) (< k0 K) (+= k0 (u 64))
            (if (and (< a_r bm) (< (+ k0 a_c) K))
              ((st-local half4 (+ sA (+ (* a_r (u ,+cbn-s64+)) a_c))
                 (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
              ((st-local half4 (+ sA (+ (* a_r (u ,+cbn-s64+)) a_c)) (call half4 (f16-lit 0.0)))))
            (if-compile m16?
              ((if (and row_ok (< (+ (shr k0 (int 5)) b_blk) nb))
                 ((decl (gptr-ro uchar) bp (+ wp (* (call ulong (+ (shr k0 (int 5)) b_blk)) (ul 18))))
                  (decl half d (ld-f16-raw bp))
                  (decl half m (* (f16-lit -8.0) d))
                  (decl (gptr-ro uchar) qp (+ (+ bp (u 2)) boff))
                  (decl ushort q0 (ld-ro ushort qp)) (decl ushort q1 (ld-ro ushort (+ qp (u 2))))
                  (decl ushort q2 (ld-ro ushort (+ qp (u 4)))) (decl ushort q3 (ld-ro ushort (+ qp (u 6))))
                  (st-local half4 (+ sb_row ksub)
                    (+ (* (call half4 (call half (bit-and q0 (u 15))) (call half (bit-and (shr q0 (u 8)) (u 15)))
                                      (call half (bit-and q1 (u 15))) (call half (bit-and (shr q1 (u 8)) (u 15)))) d) m))
                  (st-local half4 (+ (+ sb_row ksub) (u 4))
                    (+ (* (call half4 (call half (bit-and q2 (u 15))) (call half (bit-and (shr q2 (u 8)) (u 15)))
                                      (call half (bit-and q3 (u 15))) (call half (bit-and (shr q3 (u 8)) (u 15)))) d) m))
                  (st-local half4 (+ (+ sb_row ksub) (u 16))
                    (+ (* (call half4 (call half (bit-and (shr q0 (u 4)) (u 15))) (call half (shr q0 (u 12)))
                                      (call half (bit-and (shr q1 (u 4)) (u 15))) (call half (shr q1 (u 12)))) d) m))
                  (st-local half4 (+ (+ sb_row ksub) (u 20))
                    (+ (* (call half4 (call half (bit-and (shr q2 (u 4)) (u 15))) (call half (shr q2 (u 12)))
                                      (call half (bit-and (shr q3 (u 4)) (u 15))) (call half (shr q3 (u 12)))) d) m)))
                 ((st-local half4 (+ sb_row ksub) (call half4 (f16-lit 0.0)))
                  (st-local half4 (+ (+ sb_row ksub) (u 4)) (call half4 (f16-lit 0.0)))
                  (st-local half4 (+ (+ sb_row ksub) (u 16)) (call half4 (f16-lit 0.0)))
                  (st-local half4 (+ (+ sb_row ksub) (u 20)) (call half4 (f16-lit 0.0))))))
              ((decl (lptr-rw half) sb_dst (+ sb_row (* b_blk (u 32))))
               (if (and row_ok (< (+ (shr k0 (int 5)) b_blk) nb))
                 ((splice (%emit-deq-q4-full-blk L '(+ wp (* (call ulong (+ (shr k0 (int 5)) b_blk)) (ul 18))) 'sb_dst)))
                 ((for (decl uint j (u 0)) (< j (u 8)) (++ j)
                    (st-local half4 (+ sb_dst (* j (u 4))) (call half4 (f16-lit 0.0))))))))
            (barrier)
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (mma-frag ma) (mma-frag mg) (mma-frag mu)
              (mma-load ma sA  +cbn-s64+ kk sg_m #f)
              (mma-load mg sBg +cbn-s64+ kk sg_n #t)
              (mma-load mu sBu +cbn-s64+ kk sg_n #t)
              (mma-mulacc cg ma mg)
              (mma-mulacc cu ma mu))
            (barrier))
          (if-compile f16?
            ((mma-store cg sBg 32 sg_n sg_m)
             (mma-store cu sBu 32 sg_n sg_m)
             (barrier)
             (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u ,ntg))
               (decl uint r (shr i (int 5)))
               (decl uint c (bit-and i (u 31)))
               (if (< (+ n0 c) N)
                 ((set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                        (* (call mg_act (f16->f32 (ref sBg i)) act_kind) (f16->f32 (ref sBu i))))))))
            ((decl (lptr-rw float) sCg (lcast float sBg))
             (decl (lptr-rw float) sCu (lcast float sBu))
             (mma-store cg sCg 32 sg_n sg_m)
             (mma-store cu sCu 32 sg_n sg_m)
             (barrier)
             (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u ,ntg))
               (decl uint r (shr i (int 5)))
               (decl uint c (bit-and i (u 31)))
               (if (< (+ n0 c) N)
                 ((set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                        (* (call mg_act (ref sCg i) act_kind) (ref sCu i))))))))))))

;; 2-superblock/warp (`16` lanes/SB, `uint4` header + `uint2` weights = 16 weights/lane)
;; `Q4_K` `B=1` high-occupancy linear (`64t`, `NR=2` = `4` rows/TG) & fused single-X-load GLU!
(.def (Q4KHoistedLinearOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'linear dtype-sym: 'q4_k qname: "q4_k" pso-prefix: "mg_qmm"
  bm: 1 nr: 2 warps: 2 bn: 4 min-batch: 1 max-batch: 1 pso-name: "mg_qmm_zshift_q4_k_m1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d L 'mg_qmm_zshift_q4_k_m1
        ((ro uchar W 0) (ro float X 1) (rw float Y 2)
         (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
        (decl uint r0 (+ (* (gid-1d) (u 4)) (* sg (u 2))))
        (if (>= r0 N) ((return)))
        (decl uint nb (shr K (int 8)))
        (decl ulong rb (* (call ulong nb) (ul 144)))
        (decl uint sb0 (shr lane (int 4)))
        (decl uint sub (bit-and lane (u 15)))
        (decl uint pair (shr sub (int 2)))
        (decl uint off (* (bit-and sub (u 3)) (u 8)))
        (decl uint r1 (call min (+ r0 (u 1)) (- N (u 1))))
        (decl (gptr-ro uchar) p0 (+ W (* (call ulong r0) rb)))
        (decl (gptr-ro uchar) p1 (+ W (* (call ulong r1) rb)))
        (decl float a0 (f 0.0)) (decl float a1 (f 0.0))
        (for (decl uint b sb0) (< b nb) (+= b (u 2))
          (decl (gptr-ro float) xb (+ (+ (+ X (* b (u 256))) (* pair (u 64))) off))
          (decl float4 x0a (ld-ro float4 xb))       (decl float4 x0b (ld-ro float4 (+ xb (u 4))))
          (decl float4 x1a (ld-ro float4 (+ xb (u 32)))) (decl float4 x1b (ld-ro float4 (+ xb (u 36))))
          (decl float s0 ,(%sum4-pair 'x0a 'x0b))  (decl float s1 ,(%sum4-pair 'x1a 'x1b))
          (decl ulong bo (* (call ulong b) (ul 144)))
          (+= a0 (call mg_q4_k_sb2 (+ p0 bo) x0a x0b x1a x1b s0 s1 pair off))
          (+= a1 (call mg_q4_k_sb2 (+ p1 bo) x0a x0b x1a x1b s0 s1 pair off)))
        (decl float v0 (warp-sum a0)) (decl float v1 (warp-sum a1))
        (if (== lane (u 0))
          ((set! (ref Y r0) (?: add_y (+ (ref Y r0) v0) v0))
           (if (< (+ r0 (u 1)) N) ((set! (ref Y (+ r0 (u 1))) (?: add_y (+ (ref Y (+ r0 (u 1))) v1) v1)))))))))

(.def (Q4KHoistedGluOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_k qname: "q4_k" pso-prefix: "mg_glu"
  bm: 1 nr: 2 warps: 2 bn: 4 min-batch: 1 max-batch: 1 pso-name: "mg_glu_zshift_q4_k_m1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d L 'mg_glu_zshift_q4_k_m1
        ((ro uchar Wg 0) (ro uchar Wu 1) (ro float X 2) (rw float Y 3)
         (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
        (decl uint r0 (+ (* (gid-1d) (u 4)) (* sg (u 2))))
        (if (>= r0 N) ((return)))
        (decl uint nb (shr K (int 8)))
        (decl ulong rb (* (call ulong nb) (ul 144)))
        (decl uint sb0 (shr lane (int 4)))
        (decl uint sub (bit-and lane (u 15)))
        (decl uint pair (shr sub (int 2)))
        (decl uint off (* (bit-and sub (u 3)) (u 8)))
        (decl uint r1 (call min (+ r0 (u 1)) (- N (u 1))))
        (decl (gptr-ro uchar) pg0 (+ Wg (* (call ulong r0) rb)))
        (decl (gptr-ro uchar) pg1 (+ Wg (* (call ulong r1) rb)))
        (decl (gptr-ro uchar) pu0 (+ Wu (* (call ulong r0) rb)))
        (decl (gptr-ro uchar) pu1 (+ Wu (* (call ulong r1) rb)))
        (decl float g0 (f 0.0)) (decl float g1 (f 0.0))
        (decl float u0 (f 0.0)) (decl float u1 (f 0.0))
        (for (decl uint b sb0) (< b nb) (+= b (u 2))
          (decl (gptr-ro float) xb (+ (+ (+ X (* b (u 256))) (* pair (u 64))) off))
          (decl float4 x0a (ld-ro float4 xb))       (decl float4 x0b (ld-ro float4 (+ xb (u 4))))
          (decl float4 x1a (ld-ro float4 (+ xb (u 32)))) (decl float4 x1b (ld-ro float4 (+ xb (u 36))))
          (decl float s0 ,(%sum4-pair 'x0a 'x0b))  (decl float s1 ,(%sum4-pair 'x1a 'x1b))
          (decl ulong bo (* (call ulong b) (ul 144)))
          (+= g0 (call mg_q4_k_sb2 (+ pg0 bo) x0a x0b x1a x1b s0 s1 pair off))
          (+= g1 (call mg_q4_k_sb2 (+ pg1 bo) x0a x0b x1a x1b s0 s1 pair off))
          (+= u0 (call mg_q4_k_sb2 (+ pu0 bo) x0a x0b x1a x1b s0 s1 pair off))
          (+= u1 (call mg_q4_k_sb2 (+ pu1 bo) x0a x0b x1a x1b s0 s1 pair off)))
        (decl float gv0 (warp-sum g0)) (decl float uv0 (warp-sum u0))
        (decl float gv1 (warp-sum g1)) (decl float uv1 (warp-sum u1))
        (if (== lane (u 0))
          ((set! (ref Y r0) (* (call mg_act gv0 act_kind) uv0))
           (if (< (+ r0 (u 1)) N) ((set! (ref Y (+ r0 (u 1))) (* (call mg_act gv1 act_kind) uv1)))))))))

(.def (Q4KHoistedMoeDownOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'moe-down dtype-sym: 'q4_k qname: "q4_k" bm: 1 bn: 4 warps: 2
  pso-name: "mg_moe_dn_b1_q4_k"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d L 'mg_moe_dn_b1_q4_k
        ((ro uchar Wd 0) (ro float moe_act 1) (ro uint top_ids 2) (ro float top_w 3)
         (rw float ym 4) (const uint H 5) (const uint ff_e 6) (const uint K 7))
        (decl uint r0 (+ (* (gid-x) (u 4)) (* sg (u 2))))
        (if (>= r0 H) ((return)))
        (decl uint tok (gid-y))
        (decl uint slot0 (* tok K))
        (decl uint nb (shr ff_e (int 8)))
        (decl ulong rb (* (call ulong nb) (ul 144)))
        (decl ulong es (* (call ulong H) rb))
        (decl uint pair (shr lane (int 3)))
        (decl uint off  (* (bit-and lane (u 7)) (u 4)))
        (decl uint sh_p (* (bit-and pair (u 1)) (u 16)))
        (decl uint r1 (call min (+ r0 (u 1)) (- H (u 1))))
        (decl float a0 (f 0.0)) (decl float a1 (f 0.0))
        (for (decl uint k (u 0)) (< k K) (++ k)
          (decl uint slot (+ slot0 k))
          (decl uint e (ref top_ids slot))
          (decl float wgt (ref top_w slot))
          (decl (gptr-ro uchar) we (+ Wd (* (call ulong e) es)))
          (decl (gptr-ro uchar) p0 (+ we (* (call ulong r0) rb)))
          (decl (gptr-ro uchar) p1 (+ we (* (call ulong r1) rb)))
          (decl (gptr-ro float) xk (+ moe_act (* (call ulong slot) (call ulong ff_e))))
          (decl float e0 (f 0.0)) (decl float e1 (f 0.0))
          (for (decl uint b (u 0)) (< b nb) (++ b)
            (decl ulong bo (* (call ulong b) (ul 144)))
            (decl (gptr-ro uchar) b0 (+ p0 bo))
            (decl (gptr-ro uchar) b1 (+ p1 bo))
            (decl uint4 hd0 (ld-ro uint4 b0))
            (decl uint  q0  (ld-ro uint (+ (+ (+ b0 (u 16)) (* pair (u 32))) off)))
            (decl uint4 hd1 (ld-ro uint4 b1))
            (decl uint  q1  (ld-ro uint (+ (+ (+ b1 (u 16)) (* pair (u 32))) off)))
            (decl (gptr-ro float) xb (+ (+ (+ xk (* b (u 256))) (* pair (u 64))) off))
            (decl float4 x0 (ld-ro float4 xb))
            (decl float4 x1 (ld-ro float4 (+ xb (u 32))))
            (decl float s0 ,(%sum4 'x0))
            (decl float s1 ,(%sum4 'x1))
            (splice (%emit-q4k-row-dot-hoisted L 'hd0 'q0 'e0))
            (splice (%emit-q4k-row-dot-hoisted L 'hd1 'q1 'e1)))
          (+= a0 (* wgt e0))
          (+= a1 (* wgt e1)))
        (decl float s0 (warp-sum a0))
        (decl float s1 (warp-sum a1))
        (if (== lane (u 0))
          ((decl ulong ob (+ (* (call ulong tok) (call ulong H)) (call ulong r0)))
           (set! (ref ym ob) s0)
           (if (< (+ r0 (u 1)) H) ((set! (ref ym (+ ob (ul 1))) s1))))))))

(.def (NarrowF32GemvOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'linear dtype-sym: 'f32 qname: "f32" bm: 1 bn: 1 warps: 4
  pso-name: "mg_gemv_f32_fast"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_gemv_f32_fast
        ((ro float W 0) (ro float x 1) (rw float y 2)
         (const uint N 3) (const uint K 4) (const uint add_y 5))
        (decl uint r (gid-1d))
        (if (>= r N) ((return)))
        (local-array float sh 4)
        (decl (gptr-ro float) wr (+ W (* (call ulong r) (call ulong K))))
        (decl uint k4 (bit-and K (bit-not (u 3))))
        (decl float acc (f 0.0))
        (for (decl uint k (* tid (u 4))) (< k k4) (+= k (u 512))
          (decl float4 wv (ld-ro float4 (+ wr k)))
          (decl float4 xv (ld-ro float4 (+ x k)))
          (+= acc (dot wv xv)))
        (if (== tid (u 0))
          ((for (decl uint k k4) (< k K) (++ k)
             (+= acc (* (ref wr k) (ref x k))))))
        (decl float ws (warp-sum acc))
        (if (== lane (u 0)) ((set! (ref sh sg) ws)))
        (barrier)
        (if (== tid (u 0))
          ((decl float tot (+ (+ (ref sh (int 0)) (ref sh (int 1)))
                              (+ (ref sh (int 2)) (ref sh (int 3)))))
           (set! (ref y r) (?: (!= add_y (u 0)) (+ (ref y r) tot) tot)))))))

;;; =========================================================================
;;; 3. Canonical Single-Source-of-Truth POO Catalog (15 Proven Kernels)
;;; =========================================================================

(def +cbn-verify-op-catalog+
  (list
    (.cc Q4NarrowBnLinearOp. bm: 8 bk: 128 warps: 4 accum-prec: 'fp32-zero-ulp min-batch: 5 max-batch: 8)
    (.cc Q4NarrowBnGluOp.    bm: 8 bk: 64  warps: 4 accum-prec: 'fp32-zero-ulp min-batch: 5 max-batch: 8)))

(def +zero-shift-hoisted-ast-catalog+
  (append
    (list
      (.cc Q4ZeroShiftLinearOp. bm: 1 nr: 2 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftLinearOp. bm: 2 nr: 4 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftLinearOp. bm: 4 nr: 2 warps: 4 half-dot?: #t)
      (.cc Q4ZeroShiftGluOp.    bm: 1 nr: 2 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftGluOp.    bm: 2 nr: 2 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftGluOp.    bm: 4 nr: 1 warps: 4 half-dot?: #t)
      (.cc Q4ZeroShiftLmHeadOp. bm: 1 nr: 4 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftLmHeadOp. bm: 2 nr: 4 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftLmHeadOp. bm: 4 nr: 2 warps: 4 half-dot?: #t)
      (.cc Q4NarrowBnLinearOp.  bm: 16 bk: 64 warps: 8 accum-prec: 'fp32-zero-ulp min-batch: 9 max-batch: 16)
      (.cc Q4NarrowBnGluOp.     bm: 16 bk: 64 warps: 8 accum-prec: 'fp32-zero-ulp min-batch: 9 max-batch: 16)
      Q4KHoistedLinearOp.
      Q4KHoistedGluOp.
      Q4KHoistedMoeDownOp.
      NarrowF32GemvOp.)
    +cbn-verify-op-catalog+))

(def (emit-zero-shift-hoisted-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +zero-shift-hoisted-ast-catalog+ lowering))
