;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable `Q6_K` Hoisted Linear/LM-Head & Narrow FP32 GEMV Tiles
;;; (`kernel/tile-pipeline/features/graph-ast/q6k-and-narrow-hoisted-tiles.ss`).
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats)

(export
  Q6KHoistedLinearOp.
  Q6KHoistedShexpDownOp.
  Q6KHoistedLmHeadOp.
  NarrowF32GemvOp.)

;; Hoisted 2-superblock/warp (`16` lanes/SB = 1 exact 16-elem sub-block/lane with 1 single scale!,
;; `NR=1`, `128t` = `4` warps = `4` rows/TG, 2B-aligned safe `ushort` loads, IEEE-754 `0x64006400`
;; magic-bias zero-convert unpack, `0-ULP` FP32) `Q6_K` `M in {1, 2, 4, 8}` LINEAR & LM_HEAD.
(def (%emit-hoist-q6k-sb2 L bp-expr)
  (let* ((q6-2 (lambda (idx)
                 (let ((ql (%sym "ql" idx)) (qh (%sym "qh" idx)))
                   `(- ,(.call L .u32-as-f16x2
                          `(bit-or (bit-or (bit-or (bit-and (shr ,ql lsh) (u 15))
                                                   (shl (bit-and (shr ,qh hsh) (u 3)) (u 4)))
                                           (bit-or (shl (bit-and (shr ,ql (+ lsh (u 8))) (u 15)) (u 16))
                                                   (shl (bit-and (shr ,qh (+ hsh (u 8))) (u 3)) (u 20))))
                                   (u 1677747200)))
                       h1056))))
         (mk-q4 (lambda (p0 p1)
                  `(* (call float4 sc)
                      (call float4 ,(.call L .f16->f32 `(field ,p0 x)) ,(.call L .f16->f32 `(field ,p0 y))
                                   ,(.call L .f16->f32 `(field ,p1 x)) ,(.call L .f16->f32 `(field ,p1 y)))))))
    (tile-ir-stmts L
      (decl (gptr-ro uchar) bp ,bp-expr)
      (decl float d (ld-f16 (+ bp (u 208))))
      (decl float sc (* d (call float (ref (cast-ro char (+ bp (u 192))) sub))))
      (decl (gptr-ro uchar) pl (+ bp ql_off))
      (decl (gptr-ro uchar) ph (+ bp qh_off))
      (decl half2 h1056 (call half2 (f16-lit 1056.0)))
      (for-unroll (i '(0 1 2 3 4 5 6 7))
        (decl uint ,(%sym "ql" i) (call uint (ld-ro ushort (+ pl (u ,(* i 2))))))
        (decl uint ,(%sym "qh" i) (call uint (ld-ro ushort (+ ph (u ,(* i 2))))))
        (decl half2 ,(%sym "p" i) ,(q6-2 i)))
      (decl float4 w0 ,(mk-q4 'p0 'p1))
      (decl float4 w1 ,(mk-q4 'p2 'p3))
      (decl float4 w2 ,(mk-q4 'p4 'p5))
      (decl float4 w3 ,(mk-q4 'p6 'p7)))))

(def (%emit-q6k-lane-init L)
  (tile-ir-stmts L
    (decl uint sb0 (shr lane (int 4)))
    (decl uint sub (bit-and lane (u 15)))
    (decl uint half_sb (shr sub (int 3)))
    (decl uint quad (bit-and (shr sub (int 1)) (u 3)))
    (decl uint lo16 (* (bit-and sub (u 1)) (u 16)))
    (decl uint ql_off (+ (+ (* half_sb (u 64)) (* (bit-and quad (u 1)) (u 32))) lo16))
    (decl uint qh_off (+ (+ (u 128) (* half_sb (u 32))) lo16))
    (decl uint lsh (* (shr quad (int 1)) (u 4)))
    (decl uint hsh (* quad (u 2)))))

(.def (Q6KHoistedLinearOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'linear dtype-sym: 'q6_k qname: "q6_k" pso-prefix: "mg_qmm"
  bm: 8 nr: 1 warps: 4 bn: 4 min-batch: 5 max-batch: 8
  pso-name: (string-append "mg_qmm_zshift_q6_k_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((M (.@ self bm)) (ms (%iota M)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-1d L nm
          ((ro uchar W 0) (ro float X 1) (rw float Y 2)
           (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
          (decl uint r (+ (* (gid-1d) (u 4)) sg))
          (if (>= r N) ((return)))
          (decl uint nb (shr K (int 8)))
          (decl ulong rb (* (call ulong nb) (ul 210)))
          (splice (%emit-q6k-lane-init L))
          (decl (gptr-ro uchar) pr (+ W (* (call ulong r) rb)))
          (for-unroll (m ms) (decl float ,(%sym "a_" m) (f 0.0)))
          (for (decl uint b sb0) (< b nb) (+= b (u 2))
            (decl ulong bo (* (call ulong b) (ul 210)))
            (splice (%emit-hoist-q6k-sb2 L '(+ pr bo)))
            (decl uint kb (+ (* b (u 256)) (* sub (u 16))))
            (for-unroll (m ms)
              (scope
                (decl (gptr-ro float) xb
                      ,(if (= m 0) '(+ X kb)
                         `(+ X (+ (* (call ulong (call min (u ,m) (- B (u 1)))) (call ulong K)) kb))))
                (+= ,(%sym "a_" m)
                    (+ (+ (dot w0 (ld-ro float4 xb)) (dot w1 (ld-ro float4 (+ xb (u 4)))))
                       (+ (dot w2 (ld-ro float4 (+ xb (u 8)))) (dot w3 (ld-ro float4 (+ xb (u 12))))))))))
          (for-unroll (m ms)
            (if-compile (= m 0)
              ((scope
                 (decl float sv (warp-sum ,(%sym "a_" m)))
                 (if (== lane (u 0))
                   ((set! (ref Y r) (?: add_y (+ (ref Y r) sv) sv))))))
              ((if (< (u ,m) B)
                 ((decl float sv (warp-sum ,(%sym "a_" m)))
                  (if (== lane (u 0))
                    ((decl ulong yi (+ (* (ul ,m) (call ulong N)) (call ulong r)))
                     (set! (ref Y yi) (?: add_y (+ (ref Y yi) sv) sv)))))))))))))

;; Zero-barrier 2-superblock/warp (`16` lanes/SB, `NR=1`, `128t` = `4` rows/TG, `0-ULP` FP32)
;; `Q6_K` `M in {1, 2, 4}` `SHEXP_DOWN_ADD` (`ym[m*H + r] += sh_gate[m] * dot(Wd[r], act[m])`).
(.def (Q6KHoistedShexpDownOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'shared-expert-down dtype-sym: 'q6_k qname: "q6_k" pso-prefix: "mg_shexp_down"
  bm: 1 nr: 1 warps: 4 bn: 4 min-batch: 1 max-batch: 1
  pso-name: (string-append "mg_shexp_down_zshift_q6_k_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((M (.@ self bm)) (ms (%iota M)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-1d L nm
          ((ro uchar Wd 0) (ro float act 1) (ro float sh_gate 2) (rw float ym 3)
           (const uint H 4) (const uint ff 5) (const uint B 6))
          (decl uint r (+ (* (gid-1d) (u 4)) sg))
          (if (>= r H) ((return)))
          (decl uint nb (shr ff (int 8)))
          (decl ulong rb (* (call ulong nb) (ul 210)))
          (splice (%emit-q6k-lane-init L))
          (decl (gptr-ro uchar) pr (+ Wd (* (call ulong r) rb)))
          (for-unroll (m ms) (decl float ,(%sym "a_" m) (f 0.0)))
          (for (decl uint b sb0) (< b nb) (+= b (u 2))
            (decl ulong bo (* (call ulong b) (ul 210)))
            (splice (%emit-hoist-q6k-sb2 L '(+ pr bo)))
            (decl uint kb (+ (* b (u 256)) (* sub (u 16))))
            (for-unroll (m ms)
              (scope
                (decl (gptr-ro float) xb
                      ,(if (= m 0) '(+ act kb)
                         `(+ act (+ (* (call ulong (call min (u ,m) (- B (u 1)))) (call ulong ff)) kb))))
                (+= ,(%sym "a_" m)
                    (+ (+ (dot w0 (ld-ro float4 xb)) (dot w1 (ld-ro float4 (+ xb (u 4)))))
                       (+ (dot w2 (ld-ro float4 (+ xb (u 8)))) (dot w3 (ld-ro float4 (+ xb (u 12))))))))))
          (for-unroll (m ms)
            (if-compile (= m 0)
              ((scope
                 (decl float sv (warp-sum ,(%sym "a_" m)))
                 (if (== lane (u 0))
                   ((+= (ref ym r) (* (ref sh_gate (u 0)) sv))))))
              ((if (< (u ,m) B)
                 ((decl float sv (warp-sum ,(%sym "a_" m)))
                  (if (== lane (u 0))
                    ((decl ulong yi (+ (* (ul ,m) (call ulong H)) (call ulong r)))
                     (+= (ref ym yi) (* (ref sh_gate (u ,m)) sv)))))))))))))

(.def (Q6KHoistedLmHeadOp. self [ZeroShiftHoistedGemvOp.])
  op-kind: 'lm-head dtype-sym: 'q6_k qname: "q6_k" pso-prefix: "mg_lmhead"
  bm: 1
  nr: (cond ((fx<= (.@ self bm) 1) 4) ((fx<= (.@ self bm) 4) 2) (else 1))
  warps: 4
  bn: (cond ((fx<= (.@ self bm) 1) 16) ((fx<= (.@ self bm) 4) 8) (else 4))
  min-batch: 1 max-batch: 1
  pso-name: (string-append "mg_lmhead_zshift_q6_k_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((M  (.@ self bm))
             (nr (.@ self nr))
             (bn (.@ self bn))
             (rs (%iota nr))
             (ms (%iota M))
             (nm (string->symbol (.@ self pso-name))))
        (if (fx= M 1)
          (tile-kernel-1d L nm
            ((ro uchar W 0) (ro float X 1) (rw float blk_val 2) (rw uint blk_idx 3)
             (const uint V 4) (const uint H 5) (const uint B 6) (const float softcap 7) (const uint n_blks 8))
            (decl uint r0 (+ (* (gid-1d) (u 16)) (* sg (u 4))))
            (local-array float sv 4)
            (local-array uint  si 4)
            (decl uint nb (shr H (int 8)))
            (decl ulong rb (* (call ulong nb) (ul 210)))
            (splice (%emit-q6k-lane-init L))
            (decl uint vmax (- V (u 1)))
            (for-unroll (rr '(0 1 2 3))
              (decl (gptr-ro uchar) ,(%sym "pr" rr)
                    (+ W (* (call ulong (call min (+ r0 (u ,rr)) vmax)) rb)))
              (decl float ,(%sym "ar" rr) (f 0.0)))
            (if (< r0 V)
              ((for (decl uint b sb0) (< b nb) (+= b (u 2))
                 (decl uint kb (+ (* b (u 256)) (* sub (u 16))))
                 (decl (gptr-ro float) xb (+ X kb))
                 (decl float4 x0 (ld-ro float4 xb))
                 (decl float4 x1 (ld-ro float4 (+ xb (u 4))))
                 (decl float4 x2 (ld-ro float4 (+ xb (u 8))))
                 (decl float4 x3 (ld-ro float4 (+ xb (u 12))))
                 (decl ulong bo (* (call ulong b) (ul 210)))
                 (for-unroll (rr '(0 1 2 3))
                   (scope
                     (splice (%emit-hoist-q6k-sb2 L `(+ ,(%sym "pr" rr) bo)))
                     (+= ,(%sym "ar" rr)
                         (+ (+ (dot w0 x0) (dot w1 x1))
                            (+ (dot w2 x2) (dot w3 x3)))))))))
            (decl float wbv (neg (f 1e+30)))
            (decl uint  wbi (u 0))
            (for-unroll (rr '(0 1 2 3))
              (scope
                (decl float lv (warp-sum ,(%sym "ar" rr)))
                (if (== lane (u 0))
                  ((decl uint ri (+ r0 (u ,rr)))
                   (if (< ri V)
                     ((if (> softcap (f 0.0))
                        ((set! lv (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0)))))))
                      (if (> lv wbv) ((set! wbv lv) (set! wbi ri)))))))))
            (if (== lane (u 0))
              ((set! (ref sv sg) wbv)
               (set! (ref si sg) wbi)))
            (barrier)
            (if (and (== sg (u 0)) (== lane (u 0)))
              ((decl float mbv (ref sv (int 0)))
               (decl uint  mbi (ref si (int 0)))
               (for (decl uint k (u 1)) (< k (u 4)) (++ k)
                 (if (> (ref sv k) mbv) ((set! mbv (ref sv k)) (set! mbi (ref si k)))))
               (set! (ref blk_val (gid-1d)) mbv)
               (set! (ref blk_idx (gid-1d)) mbi))))
          ;; `M=2`: zero-K-barrier `NR=2` (`bn=8`, `103.9 GB/s` on cold DRAM, `-1.04ms` vs `pk_v8`).
          (tile-kernel-1d L nm
            ((ro uchar W 0) (ro float X 1) (rw float blk_val 2) (rw uint blk_idx 3)
             (const uint V 4) (const uint H 5) (const uint B 6) (const float softcap 7) (const uint n_blks 8))
            (decl uint r0 (+ (* (gid-1d) (u ,bn)) (* sg (u ,nr))))
            (local-array float sv 4)
            (local-array uint  si 4)
            (decl uint nb (shr H (int 8)))
            (decl ulong rb (* (call ulong nb) (ul 210)))
            (splice (%emit-q6k-lane-init L))
            (decl uint vmax (- V (u 1)))
            (for-unroll (rr rs)
              (decl (gptr-ro uchar) ,(%sym "pr" rr)
                    (+ W (* (call ulong (call min (+ r0 (u ,rr)) vmax)) rb)))
              (for-unroll (m ms)
                (decl float ,(%sym "a" rr "_" m) (f 0.0))))
            (if (< r0 V)
              ((for (decl uint b sb0) (< b nb) (+= b (u 2))
                 (decl ulong bo (* (call ulong b) (ul 210)))
                 (decl uint kb (+ (* b (u 256)) (* sub (u 16))))
                 (for-unroll (rr rs)
                   (scope
                     (splice (%emit-hoist-q6k-sb2 L `(+ ,(%sym "pr" rr) bo)))
                     (for-unroll (m ms)
                       (scope
                         (decl (gptr-ro float) xb
                               ,(if (= m 0) '(+ X kb)
                                  `(+ X (+ (* (call ulong (call min (u ,m) (- B (u 1)))) (call ulong H)) kb))))
                         (+= ,(%sym "a" rr "_" m)
                             (+ (+ (dot w0 (ld-ro float4 xb)) (dot w1 (ld-ro float4 (+ xb (u 4)))))
                                (+ (dot w2 (ld-ro float4 (+ xb (u 8)))) (dot w3 (ld-ro float4 (+ xb (u 12))))))))))))))
            (for-unroll (m ms)
              (splice
                (let ((reduce-m
                        (tile-ir-stmts L
                          (decl float wbv (neg (f 1e+30)))
                          (decl uint  wbi (u 0))
                          (for-unroll (rr rs)
                            (scope
                              (decl float lv (warp-sum ,(%sym "a" rr "_" m)))
                              (if (== lane (u 0))
                                ((decl uint ri (+ r0 (u ,rr)))
                                 (if (< ri V)
                                   ((if (> softcap (f 0.0))
                                      ((set! lv (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0)))))))
                                    (if (> lv wbv) ((set! wbv lv) (set! wbi ri)))))))))
                          (if (== lane (u 0))
                            ((set! (ref sv sg) wbv)
                             (set! (ref si sg) wbi)))
                          (barrier)
                          (if (and (== sg (u 0)) (== lane (u 0)))
                            ((decl float mbv (ref sv (int 0)))
                             (decl uint  mbi (ref si (int 0)))
                             (for (decl uint k (u 1)) (< k (u 4)) (++ k)
                               (if (> (ref sv k) mbv) ((set! mbv (ref sv k)) (set! mbi (ref si k)))))
                             (set! (ref blk_val (+ (* (u ,m) n_blks) (gid-1d))) mbv)
                             (set! (ref blk_idx (+ (* (u ,m) n_blks) (gid-1d))) mbi)))
                          (barrier))))
                  (if (= m 0)
                    (tile-ir-stmts L (scope (splice reduce-m)))
                    (tile-ir-stmts L (if (< (u ,m) B) ((splice reduce-m)))))))))))))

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
