;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable 8-Lane 2.5 KiB TG-LUT `PTQ1_0` (`tt=143`, 1.75 bpw) Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/ptq-tglut-tiles.ss`, ADR-0166).
;;;
;;; Upgrades `PTQ1_0` from 1-byte/lane (`26/32` lanes, `k-step=1`) to full
;;; 8-lane/block (`32/32` lanes active, `4` blocks = `512` weights/warp, `k-step=4`)
;;; with a `2,560 B` (`12` TGs/core!) local trit lookup table (`lut4[256]`, `lut1[256]`).
;;; ZERO raw vendor tokens — lowers cleanly across all 5 GPU backends!

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats)

(export
  emit-ptq-tglut-tiles-ast)

(def (%emit-ptq-lut-init L tg-threads)
  `(,(.call L .local-arr 'half4 'lut4 256)
    ,(.call L .local-arr 'half  'lut1 256)
    (for (decl uint i tid) (< i (u 256)) (+= i (u ,tg-threads))
      (decl half t0 (call half (- (call int (shr (* i (u 3)) (u 8))) (int 1))))
      (decl half t1 (call half (- (call int (shr (* (bit-and (* i (u 3))  (u 255)) (u 3)) (u 8))) (int 1))))
      (decl half t2 (call half (- (call int (shr (* (bit-and (* i (u 9))  (u 255)) (u 3)) (u 8))) (int 1))))
      (decl half t3 (call half (- (call int (shr (* (bit-and (* i (u 27)) (u 255)) (u 3)) (u 8))) (int 1))))
      (decl half t4 (call half (- (call int (shr (* (bit-and (* i (u 81)) (u 255)) (u 3)) (u 8))) (int 1))))
      (set! (ref lut4 i) (call half4 t0 t1 t2 t3))
      (set! (ref lut1 i) t4))
    ,(.call L .local-sync)))

;; Load 16 FP32 activations for lane `it = lane & 7` in 128-elem block at `xp = X_m + b*128`.
(def (%emit-ptq-load-x L m xp)
  (let ((y0 (%sym "y0_" m)) (y1 (%sym "y1_" m)) (y2 (%sym "y2_" m)) (yr (%sym "yr_" m)))
    `((decl half4 ,y0 ,(.call L .f32x4->f16x4
                         `(call float4 (ref ,xp it2) (ref ,xp (+ it2 (u 16)))
                                       (ref ,xp (+ it2 (u 32))) (ref ,xp (+ it2 (u 48))))))
      (decl half4 ,y1 ,(.call L .f32x4->f16x4
                         `(call float4 (ref ,xp (+ it2 (u 1))) (ref ,xp (+ it2 (u 17)))
                                       (ref ,xp (+ it2 (u 33))) (ref ,xp (+ it2 (u 49))))))
      (decl half4 ,y2 ,(.call L .f32x4->f16x4
                         `(call float4 (ref ,xp (+ (u 80) it)) (ref ,xp (+ (u 88) it))
                                       (ref ,xp (+ (u 96) it)) (ref ,xp (+ (u 104) it)))))
      (decl half4 ,yr ,(.call L .f32x4->f16x4
                         `(call float4 (ref ,xp (+ it2 (u 64))) (ref ,xp (+ it2 (u 65)))
                                       (ref ,xp (+ (u 112) it)) (ref ,xp (+ (u 120) it))))))))

;; Unpack 16 ternary weights from 28B block `bp` via TG-LUT -> 4 half4 weight vectors + scale d.
(def (%emit-ptq-unpack-row L tag bp)
  (let ((p (%sym "bp_" tag)) (qs (%sym "qs_" tag))
        (b0 (%sym "b0_" tag)) (b1 (%sym "b1_" tag)) (b2 (%sym "b2_" tag)) (b3 (%sym "b3_" tag))
        (l3 (%sym "l3_" tag)))
    `((decl ,(.call L .gptr-ro 'uchar) ,p ,bp)
      (decl float  ,(%sym "d_" tag) ,(.call L .ld-f16 `(+ ,p (u 26))))
      (decl ushort ,qs ,(.call L .ld-ro 'ushort `(+ ,p it2)))
      (decl uint   ,b0 (bit-and (call uint ,qs) (u 255)))
      (decl uint   ,b1 (shr (call uint ,qs) (u 8)))
      (decl uint   ,b2 (call uint (ref ,p (+ (u 16) it))))
      (decl uint   ,b3 (call uint (ref ,p (+ (u 24) (bit-and it (u 1))))))
      (decl half4  ,(%sym "w0_" tag) (ref lut4 ,b0))
      (decl half4  ,(%sym "w1_" tag) (ref lut4 ,b1))
      (decl half4  ,(%sym "w2_" tag) (ref lut4 ,b2))
      (decl half4  ,l3 (ref lut4 ,b3))
      (decl half4  ,(%sym "wr_" tag)
            (call half4 (ref lut1 ,b0) (ref lut1 ,b1) (ref lut1 ,b2)
                        (?: (== trit_k (u 0)) (field ,l3 x)
                            (?: (== trit_k (u 1)) (field ,l3 y)
                                (?: (== trit_k (u 2)) (field ,l3 z) (field ,l3 w)))))))))

(def (%emit-ptq-dot L tag m)
  `(* ,(%sym "d_" tag)
      ,(.call L .f16->f32
              `(+ (+ ,(.call L .dot (%sym "w0_" tag) (%sym "y0_" m))
                     ,(.call L .dot (%sym "w1_" tag) (%sym "y1_" m)))
                  (+ ,(.call L .dot (%sym "w2_" tag) (%sym "y2_" m))
                     ,(.call L .dot (%sym "wr_" tag) (%sym "yr_" m)))))))

;; (A) 8-Lane TG-LUT PTQ1_0 LINEAR (`M in {1, 2, 4, 8}`, `NR=4` for M<=4, `NR=2` for M=8)
(def (%emit-qmm-tglut-ptq1 L M)
  (let* ((NR (if (<= M 4) 4 2)) (rtg (* 4 NR))
         (rs (%iota NR)) (ms (%iota M))
         (nm (%sym "mg_qmm_tglut_ptq1_m" M))
         (xp (list->vector (map (lambda (m) (%sym "xm_" m)) ms)))
         (rp (list->vector (map (lambda (r) (%sym "pr_" r)) rs))))
    (.call L .kernel-1d-tid nm
      (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'W 0)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'X 1)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 2)
            (.call L .const-arg 'uint 'N 3)
            (.call L .const-arg 'uint 'K 4)
            (.call L .const-arg 'uint 'B 5)
            (.call L .const-arg 'uint 'add_y 6))
      `(,@(%emit-ptq-lut-init L 128)
        (decl uint r0 (+ (* ,(.call L .gid-1d) (u ,rtg)) (* sg (u ,NR))))
        (if (>= r0 N) ((return)))
        (decl uint nb (shr K (int 7)))
        (decl ulong rb (* (call ulong nb) (ul 28)))
        (decl uint blk0 (shr lane (int 3)))
        (decl uint it (bit-and lane (u 7)))
        (decl uint it2 (* it (u 2)))
        (decl uint trit_k (shr it (int 1)))
        ,@(map (lambda (m)
                 `(decl ,(.call L .gptr-ro 'float) ,(vector-ref xp m)
                        (+ X (* (call ulong (call min (u ,m) (- B (u 1)))) (call ulong K)))))
               ms)
        ,@(map (lambda (r)
                 `(decl ,(.call L .gptr-ro 'uchar) ,(vector-ref rp r)
                        (+ W (* (call ulong (call min (+ r0 (u ,r)) (- N (u 1)))) rb))))
               rs)
        ,@(apply append (map (lambda (r) (map (lambda (m) `(decl float ,(%sym "a" r "_" m) (f 0.0))) ms)) rs))
        (for (decl uint b blk0) (< b nb) (+= b (u 4))
          (decl uint bbase (* b (u 128)))
          ,@(apply append (map (lambda (m) (%emit-ptq-load-x L m `(+ ,(vector-ref xp m) bbase))) ms))
          (decl ulong bo (* (call ulong b) (ul 28)))
          ,@(map (lambda (r)
                   `(scope
                      ,@(%emit-ptq-unpack-row L (%sym "r" r) `(+ ,(vector-ref rp r) bo))
                      ,@(map (lambda (m) `(+= ,(%sym "a" r "_" m) ,(%emit-ptq-dot L (%sym "r" r) m))) ms)))
                 rs))
        ,@(apply append
            (map (lambda (m)
                   (let ((body
                           (map (lambda (r)
                                  `(scope
                                     (decl float sv ,(.call L .warp-sum (%sym "a" r "_" m)))
                                     (if (and (== lane (u 0)) (< (+ r0 (u ,r)) N))
                                       ((decl ulong idx (+ (* (ul ,m) (call ulong N)) (call ulong (+ r0 (u ,r)))))
                                        (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) sv) sv))))))
                                rs)))
                     (if (= m 0) body `((if (< (u ,m) B) ,body)))))
                 ms))))))

;; (B) 8-Lane TG-LUT PTQ1_0 Fused GLU (`M in {1, 2, 4, 8}`, `NR=2` for M<=4, `NR=1` for M=8)
(def (%emit-glu-tglut-ptq1 L M)
  (let* ((NR (if (<= M 4) 2 1)) (rtg (* 4 NR))
         (rs (%iota NR)) (ms (%iota M))
         (nm (%sym "mg_glu_tglut_ptq1_m" M))
         (xp (list->vector (map (lambda (m) (%sym "xm_" m)) ms)))
         (gp (list->vector (map (lambda (r) (%sym "pg_" r)) rs)))
         (up (list->vector (map (lambda (r) (%sym "pu_" r)) rs))))
    (.call L .kernel-1d-tid nm
      (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'Wg 0)
            (.call L .buf-arg (.call L .gptr-ro 'uchar) 'Wu 1)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'X 2)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 3)
            (.call L .const-arg 'uint 'N 4)
            (.call L .const-arg 'uint 'K 5)
            (.call L .const-arg 'uint 'B 6)
            (.call L .const-arg 'uint 'act_kind 7))
      `(,@(%emit-ptq-lut-init L 128)
        (decl uint r0 (+ (* ,(.call L .gid-1d) (u ,rtg)) (* sg (u ,NR))))
        (if (>= r0 N) ((return)))
        (decl uint nb (shr K (int 7)))
        (decl ulong rb (* (call ulong nb) (ul 28)))
        (decl uint blk0 (shr lane (int 3)))
        (decl uint it (bit-and lane (u 7)))
        (decl uint it2 (* it (u 2)))
        (decl uint trit_k (shr it (int 1)))
        ,@(map (lambda (m)
                 `(decl ,(.call L .gptr-ro 'float) ,(vector-ref xp m)
                        (+ X (* (call ulong (call min (u ,m) (- B (u 1)))) (call ulong K)))))
               ms)
        ,@(apply append
            (map (lambda (r)
                   `((decl uint ,(%sym "ri_" r) (call min (+ r0 (u ,r)) (- N (u 1))))
                     (decl ,(.call L .gptr-ro 'uchar) ,(vector-ref gp r) (+ Wg (* (call ulong ,(%sym "ri_" r)) rb)))
                     (decl ,(.call L .gptr-ro 'uchar) ,(vector-ref up r) (+ Wu (* (call ulong ,(%sym "ri_" r)) rb)))))
                 rs))
        ,@(apply append
            (map (lambda (r) (apply append (map (lambda (m) `((decl float ,(%sym "g" r "_" m) (f 0.0))
                                                              (decl float ,(%sym "u" r "_" m) (f 0.0)))) ms))) rs))
        (for (decl uint b blk0) (< b nb) (+= b (u 4))
          (decl uint bbase (* b (u 128)))
          ,@(apply append (map (lambda (m) (%emit-ptq-load-x L m `(+ ,(vector-ref xp m) bbase))) ms))
          (decl ulong bo (* (call ulong b) (ul 28)))
          ,@(apply append
              (map (lambda (r)
                     `((scope
                         ,@(%emit-ptq-unpack-row L (%sym "g" r) `(+ ,(vector-ref gp r) bo))
                         ,@(map (lambda (m) `(+= ,(%sym "g" r "_" m) ,(%emit-ptq-dot L (%sym "g" r) m))) ms))
                       (scope
                         ,@(%emit-ptq-unpack-row L (%sym "u" r) `(+ ,(vector-ref up r) bo))
                         ,@(map (lambda (m) `(+= ,(%sym "u" r "_" m) ,(%emit-ptq-dot L (%sym "u" r) m))) ms))))
                   rs)))
        ,@(apply append
            (map (lambda (m)
                   (let ((body
                           (map (lambda (r)
                                  `(scope
                                     (decl float gv ,(.call L .warp-sum (%sym "g" r "_" m)))
                                     (decl float uv ,(.call L .warp-sum (%sym "u" r "_" m)))
                                     (if (and (== lane (u 0)) (< (+ r0 (u ,r)) N))
                                       ((set! (ref Y (+ (* (ul ,m) (call ulong N)) (call ulong (+ r0 (u ,r)))))
                                              (* (call mg_act gv act_kind) uv))))))
                                rs)))
                     (if (= m 0) body `((if (< (u ,m) B) ,body)))))
                 ms))))))

(def (emit-ptq-tglut-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-qmm-tglut-ptq1 lowering 1)
    (%emit-qmm-tglut-ptq1 lowering 2)
    (%emit-qmm-tglut-ptq1 lowering 4)
    (%emit-qmm-tglut-ptq1 lowering 8)
    (%emit-glu-tglut-ptq1 lowering 1)
    (%emit-glu-tglut-ptq1 lowering 2)
    (%emit-glu-tglut-ptq1 lowering 4)
    (%emit-glu-tglut-ptq1 lowering 8)))
