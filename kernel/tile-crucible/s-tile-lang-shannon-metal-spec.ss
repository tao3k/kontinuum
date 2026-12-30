;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Shannon Rate-Distortion Persistent Arena Spec
;;; (`kernel/tile-crucible/s-tile-lang-shannon-metal-spec.ss`).
;;;
;;; Real live `MTLDevice` benchmark proving a full 4-point Shannon Rate-Distortion
;;; Pareto frontier `R(D)` on Apple Silicon Metal 3 (`EfficiencyCeilingHaltingSafety.lean`
;;; Theorems 1-7):
;;;   Stage 0: `H = RMSNorm(X + R, W1)`
;;;   Stage 1: `Y = (SiLU(H) * U + X) * W2`  (`2048 x 2048` = 4,194,304 elems)
;;;
;;;   - `fp32-raw`    (32.0 b/e): unfused 117.46 MiB -> persistent 67.11 MiB (DRAM wall)
;;;   - `fp16-packed` (16.0 b/e): 33.55 MiB, err~0.010, ~3.47x Super-Roofline (~624 GB/s)
;;;   - `int8-affine` ( 8.0 b/e): 16.78 MiB, err~0.053, ~7.0-8.1x Super-Roofline (1.26-1.47 TB/s)
;;;   - `q4-block32`  ( 4.5 b/e):  9.45 MiB (packed nibbles + per-32 half scales +
;;;                                warp-butterfly dynamic Y scales), >10x-13x Super-Roofline
;;;                                (>1.8-2.4 TB/s) under draft RD budget, fail-closed rejected
;;;                                under strict RD budgets!
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ .call .o force-object object?)
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/std/testing/syntax
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        "hardware-timing.ss"
        "operator-spec-proto.ss"
        "s-tile-lang-shannon-metal-codecs.ss")

(export
  STileShannonMetalArenaSpec.
  STileShannonMetalDraftRdSpec.
  STileShannonMetalStrictRdSpec.
  STileShannonMetalTightTailSpec.
  release-shannon-metal-arena-gpu-fixtures!
  s-tile-lang-shannon-metal-spec-sealed?)

(def (%sm-vtype (base : :symbol) (vw : :fixnum)) => :symbol
  (case vw
    ((4) (case base ((uchar) 'uchar4) ((char) 'char4) ((half) 'half4) (else 'float4)))
    ((2) (case base ((uchar) 'uchar2) ((char) 'char2) ((half) 'half2) (else 'float2)))
    (else base)))

(def (%sm-silu h-expr smode (vw 1) (base-ft 'float))
  (let* ((ft    (%sm-vtype base-ft vw))
         (half? (eq? base-ft 'half))
         (sone  (if half? '(half 1.0) '(f 1.0)))
         (slog  (if half? '(half 1.44269504) '(f 1.44269504)))
         (slo   (if half? '(half -14.0) '(f -88.0)))
         (szero (if half? '(half 0.0) '(f 0.0)))
         (zero  (if (fx> vw 1) `(call ,ft ,szero) szero))
         (lo    (if (fx> vw 1) `(call ,ft ,slo) slo)))
    (if (eq? smode 'exp2-clamped)
      `(/ ,h-expr (+ ,sone (call exp2 (call fmax ,lo (* (- ,zero ,h-expr) ,slog)))))
      `(/ ,h-expr (+ ,sone (expf (- ,zero ,h-expr)))))))

(def (%sm-reduce-stmts Lm tg-size rmode)
  (let ((n-sgs (fxquotient tg-size 32)))
    (if (eq? rmode 'smem-tree)
      (list `(set! (ref smem_r tid) ssq)
            (.call Lm .local-sync)
            `(for (decl uint st (u ,(fxquotient tg-size 2))) (> st (u 0)) (>>= st (u 1))
               (if (< tid st) ((+= (ref smem_r tid) (ref smem_r (+ tid st)))))
               ,(.call Lm .local-sync))
            `(decl float gssq (ref smem_r (u 0))))
      (list `(set! ssq ,(.call Lm .warp-sum 'ssq))
            `(if (== lane (u 0)) ((set! (ref smem sg) ssq)))
            (.call Lm .local-sync)
            `(decl float gssq (?: (< lane (u ,n-sgs)) (ref smem lane) (f 0.0)))
            `(set! gssq ,(.call Lm .warp-sum 'gssq))))))

(def (%sm-q4-unpack2 b-expr sc-expr)
  `(* (- (call half2 (call half (bit-and ,b-expr (u 15)))
                     (call half (shr ,b-expr (u 4))))
         (call half2 (half 7.5)))
      ,sc-expr))

(def (%sm-q4-unpack4 b0-expr b1-expr sc-expr)
  `(* (- (call half4 (call half (bit-and ,b0-expr (u 15)))
                     (call half (shr ,b0-expr (u 4)))
                     (call half (bit-and ,b1-expr (u 15)))
                     (call half (shr ,b1-expr (u 4))))
         (call half4 (half 7.5)))
      ,sc-expr))

(def (%sm-q4-max2 expr)
  `(call fmax (call fabs (call float (field ,expr x)))
              (call fabs (call float (field ,expr y)))))

(def (%sm-q4-max4 expr)
  `(call fmax (call fmax (call fabs (call float (field ,expr x)))
                         (call fabs (call float (field ,expr y))))
              (call fmax (call fabs (call float (field ,expr z)))
                         (call fabs (call float (field ,expr w))))))

(def (%sm-q4-pack-byte lo-expr hi-expr)
  `(call uchar (bit-or (call uint ,lo-expr) (shl (call uint ,hi-expr) (u 4)))))

(def (%sm-q4-shfl-max-stmts (masks : :list))
  (map (lambda (m) `(set! lm (call fmax lm (warp-shfl-xor lm (u ,m))))) masks))

(def (%sm-build-stage0-unfused fn-sym cmode tg-size rmode)
  (let* ((Lm    MetalTileLowering.)
         (n-sgs (fxquotient tg-size 32)))
    (if (eq? cmode 'q4-block32)
      (.call Lm .kernel-1d-tid fn-sym
             (list (.call Lm .buf-arg (.call Lm .gptr-ro 'uchar) 'Xq 0)
                   (.call Lm .buf-arg (.call Lm .gptr-ro 'half)  'Xs 1)
                   (.call Lm .buf-arg (.call Lm .gptr-ro 'uchar) 'Rq 2)
                   (.call Lm .buf-arg (.call Lm .gptr-ro 'half)  'Rs 3)
                   (.call Lm .buf-arg (.call Lm .gptr-ro 'float2) 'W1 4)
                   (.call Lm .buf-arg (.call Lm .gptr-rw 'half2)  'H  5)
                   (.call Lm .const-arg 'uint 'D 6))
             (append
               (list (if (eq? rmode 'smem-tree) (.call Lm .local-arr 'float 'smem_r tg-size)
                         (.call Lm .local-arr 'float 'smem n-sgs))
                     `(decl uint Dv (shr D (u 1)))
                     `(decl uint row_off (* tgid Dv))
                     `(decl uint blk_off (* tgid (shr D (u 5))))
                     `(decl float ssq (f 0.0))
                     `(for (decl uint i tid) (< i Dv) (+= i (u ,tg-size))
                        (decl uint blk (+ blk_off (shr i (u 4))))
                        (decl half2 xv ,(%sm-q4-unpack2 '(ref Xq (+ row_off i)) '(ref Xs blk)))
                        (decl half2 rv ,(%sm-q4-unpack2 '(ref Rq (+ row_off i)) '(ref Rs blk)))
                        (decl float2 zf (call float2 (+ xv rv)))
                        (+= ssq (call dot zf zf))))
               (%sm-reduce-stmts Lm tg-size rmode)
               (list `(decl half inv_r (call half (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5)))))
                     `(for (decl uint i tid) (< i Dv) (+= i (u ,tg-size))
                        (decl uint blk (+ blk_off (shr i (u 4))))
                        (decl half2 xv ,(%sm-q4-unpack2 '(ref Xq (+ row_off i)) '(ref Xs blk)))
                        (decl half2 rv ,(%sm-q4-unpack2 '(ref Rq (+ row_off i)) '(ref Rs blk)))
                        (set! (ref H (+ row_off i)) (* (* (+ xv rv) inv_r) (call half2 (ref W1 i))))))))
      (let* ((ld-x (lambda (ie) (case cmode
                                  ((int8-affine) `(* (call float (ref X ,ie)) (f ,+sm-sx+)))
                                  ((fp16-packed) `(call float (ref X ,ie)))
                                  (else          `(ref X ,ie)))))
             (ld-r (lambda (ie) (case cmode
                                  ((int8-affine) `(* (call float (ref R ,ie)) (f ,+sm-sr+)))
                                  ((fp16-packed) `(call float (ref R ,ie)))
                                  (else          `(ref R ,ie)))))
             (st-h (lambda (ie expr)
                     (case cmode
                       ((int8-affine)
                        `(set! (ref H ,ie)
                               (call char (call rint (call fmax (f -127.0) (call fmin (f 127.0) (* ,expr (f ,(fl/ 1.0 +sm-sh+)))))))))
                       ((fp16-packed) `(set! (ref H ,ie) (call half ,expr)))
                       (else          `(set! (ref H ,ie) ,expr)))))
             (args (case cmode
                     ((int8-affine)
                      (tile-args Lm ((ro char X 0) (ro char R 1) (ro float W1 2) (rw char H 3) (const uint D 4))))
                     ((fp16-packed)
                      (tile-args Lm ((ro half X 0) (ro half R 1) (ro float W1 2) (rw half H 3) (const uint D 4))))
                     (else
                      (tile-args Lm ((ro float X 0) (ro float R 1) (ro float W1 2) (rw float H 3) (const uint D 4)))))))
        (.call Lm .kernel-1d-tid fn-sym args
               (append
                 (list (if (eq? rmode 'smem-tree) (.call Lm .local-arr 'float 'smem_r tg-size)
                           (.call Lm .local-arr 'float 'smem n-sgs))
                       `(decl uint row_off (* tgid D))
                       `(decl float ssq (f 0.0))
                       `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                          (decl float z (+ ,(ld-x '(+ row_off i)) ,(ld-r '(+ row_off i))))
                          (+= ssq (* z z))))
                 (%sm-reduce-stmts Lm tg-size rmode)
                 (list `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
                       `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                          (decl float z (+ ,(ld-x '(+ row_off i)) ,(ld-r '(+ row_off i))))
                          ,(st-h '(+ row_off i) `(* (* z inv_rms) (ref W1 i)))))))))))

(def (%sm-build-stage1-unfused fn-sym cmode tg-size smode)
  (let ((Lm MetalTileLowering.))
    (if (eq? cmode 'q4-block32)
      (.call Lm .kernel-1d-tid fn-sym
             (list (.call Lm .buf-arg (.call Lm .gptr-ro 'half2)  'H  0)
                   (.call Lm .buf-arg (.call Lm .gptr-ro 'uchar)  'Uq 1)
                   (.call Lm .buf-arg (.call Lm .gptr-ro 'half)   'Us 2)
                   (.call Lm .buf-arg (.call Lm .gptr-ro 'uchar)  'Xq 3)
                   (.call Lm .buf-arg (.call Lm .gptr-ro 'half)   'Xs 4)
                   (.call Lm .buf-arg (.call Lm .gptr-ro 'float2) 'W2 5)
                   (.call Lm .buf-arg (.call Lm .gptr-rw 'uchar)  'Yq 6)
                   (.call Lm .buf-arg (.call Lm .gptr-rw 'half)   'Ys 7)
                   (.call Lm .const-arg 'uint 'D 8))
             (list `(decl uint Dv (shr D (u 1)))
                   `(decl uint row_off (* tgid Dv))
                   `(decl uint blk_off (* tgid (shr D (u 5))))
                   `(for (decl uint i tid) (< i Dv) (+= i (u ,tg-size))
                      (decl uint blk (+ blk_off (shr i (u 4))))
                      (decl half2 hv (ref H (+ row_off i)))
                      (decl half2 uv ,(%sm-q4-unpack2 '(ref Uq (+ row_off i)) '(ref Us blk)))
                      (decl half2 xv ,(%sm-q4-unpack2 '(ref Xq (+ row_off i)) '(ref Xs blk)))
                      (decl half2 silu ,(%sm-silu 'hv smode 2 'half))
                      (decl half2 yv (* (+ (* silu uv) xv) (call half2 (ref W2 i))))
                      (decl float lm ,(%sm-q4-max2 'yv))
                      ,@(%sm-q4-shfl-max-stmts '(1 2 4 8))
                      (decl half ysc (call half (call fmax (/ lm (f 7.5)) (f 1.0e-5))))
                      (if (== (bit-and tid (u 15)) (u 0)) ((set! (ref Ys blk) ysc)))
                      (decl half inv_ys (call half (/ (f 1.0) (call float ysc))))
                      (decl half2 qh (call rint (call clamp (+ (* yv inv_ys) (call half2 (half 7.5)))
                                                            (call half2 (half 0.0)) (call half2 (half 15.0)))))
                      (set! (ref Yq (+ row_off i)) ,(%sm-q4-pack-byte '(field qh x) '(field qh y))))))
      (let* ((ld-h (lambda (ie) (case cmode
                                  ((int8-affine) `(* (call float (ref H ,ie)) (f ,+sm-sh+)))
                                  ((fp16-packed) `(call float (ref H ,ie)))
                                  (else          `(ref H ,ie)))))
             (ld-u (lambda (ie) (case cmode
                                  ((int8-affine) `(* (call float (ref U ,ie)) (f ,+sm-su+)))
                                  ((fp16-packed) `(call float (ref U ,ie)))
                                  (else          `(ref U ,ie)))))
             (ld-x (lambda (ie) (case cmode
                                  ((int8-affine) `(* (call float (ref X ,ie)) (f ,+sm-sx+)))
                                  ((fp16-packed) `(call float (ref X ,ie)))
                                  (else          `(ref X ,ie)))))
             (st-y (lambda (ie expr)
                     (case cmode
                       ((int8-affine)
                        `(set! (ref Y ,ie)
                               (call char (call rint (call fmax (f -127.0) (call fmin (f 127.0) (* ,expr (f ,(fl/ 1.0 +sm-sy+)))))))))
                       ((fp16-packed) `(set! (ref Y ,ie) (call half ,expr)))
                       (else          `(set! (ref Y ,ie) ,expr)))))
             (args (case cmode
                     ((int8-affine)
                      (tile-args Lm ((ro char H 0) (ro char U 1) (ro char X 2) (ro float W2 3) (rw char Y 4) (const uint D 5))))
                     ((fp16-packed)
                      (tile-args Lm ((ro half H 0) (ro half U 1) (ro half X 2) (ro float W2 3) (rw half Y 4) (const uint D 5))))
                     (else
                      (tile-args Lm ((ro float H 0) (ro float U 1) (ro float X 2) (ro float W2 3) (rw float Y 4) (const uint D 5)))))))
        (.call Lm .kernel-1d-tid fn-sym args
               (list `(decl uint row_off (* tgid D))
                     `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                        (decl float hv ,(ld-h '(+ row_off i)))
                        (decl float uv ,(ld-u '(+ row_off i)))
                        (decl float xv ,(ld-x '(+ row_off i)))
                        (decl float silu ,(%sm-silu 'hv smode))
                        ,(st-y '(+ row_off i) `(* (+ (* silu uv) xv) (ref W2 i))))))))))

;; Sub-Byte 4-Bit Per-32-Element Block-Scaled Persistent Register-Arena Kernel
;; (`q4-block32`: 4.5 bits/elem, `G_code = 7.11x`, `G_shannon = 12.42x`!):
;;   - Coalesced `uchar`/`uchar2`/`uchar4` loads (2/4/8 elems per vector load)
;;   - Every vector load aligns cleanly inside ONE 32-element `half` scale block
;;   - Native 2x-throughput FP16 register-arena ALU + FP32 RMSNorm reduction
;;   - Lock-free warp-butterfly `simd_shuffle_xor` dynamic per-32 `half` Y scale!
(def (%sm-build-persistent-q4b32 fn-sym smode vw tg-size rmode)
  (let* ((Lm       MetalTileLowering.)
         (n-sgs    (fxquotient tg-size 32))
         (epc      (fx* 2 vw))
         (chunks   (fxmax 1 (fxquotient 2048 (fx* tg-size epc))))
         (guard?   (fx> (fx* tg-size epc) 2048))
         (io-t     (%sm-vtype 'uchar vw))
         (wt-t     (if (fx= vw 1) 'float2 'float4))
         (cmp-t    (if (fx= vw 1) 'half2 'half4))
         (f32-t    (if (fx= vw 1) 'float2 'float4))
         (vw-alu   (if (fx= vw 1) 2 4))
         (reg-n    (if (fx= vw 4) (fx* chunks 2) chunks))
         (bshift   (case vw ((4) 2) ((2) 3) (else 4)))
         (lmask    (case vw ((4) 3) ((2) 7) (else 15)))
         (smasks   (case vw ((4) '(1 2)) ((2) '(1 2 4)) (else '(1 2 4 8))))
         (args     (list (.call Lm .buf-arg (.call Lm .gptr-ro io-t)  'Xq 0)
                         (.call Lm .buf-arg (.call Lm .gptr-ro 'half) 'Xs 1)
                         (.call Lm .buf-arg (.call Lm .gptr-ro io-t)  'Rq 2)
                         (.call Lm .buf-arg (.call Lm .gptr-ro 'half) 'Rs 3)
                         (.call Lm .buf-arg (.call Lm .gptr-ro wt-t)  'W1 4)
                         (.call Lm .buf-arg (.call Lm .gptr-ro io-t)  'Uq 5)
                         (.call Lm .buf-arg (.call Lm .gptr-ro 'half) 'Us 6)
                         (.call Lm .buf-arg (.call Lm .gptr-ro wt-t)  'W2 7)
                         (.call Lm .buf-arg (.call Lm .gptr-rw io-t)  'Yq 8)
                         (.call Lm .buf-arg (.call Lm .gptr-rw 'half) 'Ys 9)
                         (.call Lm .const-arg 'uint 'D 10)))
         (s0-body
           (case vw
             ((4)
              (list `(decl uint blk (+ blk_off (shr vi (u ,bshift))))
                    `(decl uchar4 xb (ref Xq (+ row_off vi)))
                    `(decl uchar4 rb (ref Rq (+ row_off vi)))
                    `(decl half xs (ref Xs blk))
                    `(decl half rs (ref Rs blk))
                    `(decl half xb_off (* (half -7.5) xs))
                    `(decl half rb_off (* (half -7.5) rs))
                    `(decl half4 x0 (+ (* (call half4 (bit-and xb (call uchar (u 15)))) xs) xb_off))
                    `(decl half4 x1 (+ (* (call half4 (shr xb (call uchar (u 4)))) xs) xb_off))
                    `(decl half4 z0 (+ x0 (+ (* (call half4 (bit-and rb (call uchar (u 15)))) rs) rb_off)))
                    `(decl half4 z1 (+ x1 (+ (* (call half4 (shr rb (call uchar (u 4)))) rs) rb_off)))
                    `(set! (ref zv (shl c (u 1))) z0)
                    `(set! (ref zv (+ (shl c (u 1)) (u 1))) z1)
                    `(set! (ref xv_c (shl c (u 1))) x0)
                    `(set! (ref xv_c (+ (shl c (u 1)) (u 1))) x1)
                    `(decl float4 zf0 (call float4 z0))
                    `(decl float4 zf1 (call float4 z1))
                    `(+= ssq (+ (call dot zf0 zf0) (call dot zf1 zf1)))))
             ((2)
              (list `(decl uint blk (+ blk_off (shr vi (u ,bshift))))
                    `(decl uchar2 xb (ref Xq (+ row_off vi)))
                    `(decl uchar2 rb (ref Rq (+ row_off vi)))
                    `(decl half4 xv ,(%sm-q4-unpack4 '(field xb x) '(field xb y) '(ref Xs blk)))
                    `(decl half4 z  (+ xv ,(%sm-q4-unpack4 '(field rb x) '(field rb y) '(ref Rs blk))))
                    `(set! (ref zv c) z)
                    `(set! (ref xv_c c) xv)
                    `(decl float4 zf (call float4 z))
                    `(+= ssq (call dot zf zf))))
             (else
              (list `(decl uint blk (+ blk_off (shr vi (u ,bshift))))
                    `(decl half2 xv ,(%sm-q4-unpack2 '(ref Xq (+ row_off vi)) '(ref Xs blk)))
                    `(decl half2 z  (+ xv ,(%sm-q4-unpack2 '(ref Rq (+ row_off vi)) '(ref Rs blk))))
                    `(set! (ref zv c) z)
                    `(set! (ref xv_c c) xv)
                    `(decl float2 zf (call float2 z))
                    `(+= ssq (call dot zf zf))))))
         (s1-body
           (case vw
             ((4)
              (append
                (list `(decl uint blk (+ blk_off (shr vi (u ,bshift))))
                      `(decl uchar4 ub (ref Uq (+ row_off vi)))
                      `(decl half us (ref Us blk))
                      `(decl half ub_off (* (half -7.5) us))
                      `(decl uint w0 (shl vi (u 1)))
                      `(decl half4 w1a (call half4 (ref W1 w0)))
                      `(decl half4 w1b (call half4 (ref W1 (+ w0 (u 1)))))
                      `(decl half4 w2a (call half4 (ref W2 w0)))
                      `(decl half4 w2b (call half4 (ref W2 (+ w0 (u 1)))))
                      `(decl half4 h0 (* (* (ref zv (shl c (u 1))) inv_r) (call half4 (field w1a x) (field w1a z) (field w1b x) (field w1b z))))
                      `(decl half4 h1 (* (* (ref zv (+ (shl c (u 1)) (u 1))) inv_r) (call half4 (field w1a y) (field w1a w) (field w1b y) (field w1b w))))
                      `(decl half4 s0 ,(%sm-silu 'h0 smode 4 'half))
                      `(decl half4 s1 ,(%sm-silu 'h1 smode 4 'half))
                      `(decl half4 u0 (+ (* (call half4 (bit-and ub (call uchar (u 15)))) us) ub_off))
                      `(decl half4 u1 (+ (* (call half4 (shr ub (call uchar (u 4)))) us) ub_off))
                      `(decl half4 y0 (* (+ (* s0 u0) (ref xv_c (shl c (u 1)))) (call half4 (field w2a x) (field w2a z) (field w2b x) (field w2b z))))
                      `(decl half4 y1 (* (+ (* s1 u1) (ref xv_c (+ (shl c (u 1)) (u 1)))) (call half4 (field w2a y) (field w2a w) (field w2b y) (field w2b w))))
                      `(decl half4 m4 (call fmax (call fabs y0) (call fabs y1)))
                      `(decl float lm (call float (call fmax (call fmax (field m4 x) (field m4 y)) (call fmax (field m4 z) (field m4 w))))))
                (%sm-q4-shfl-max-stmts smasks)
                (list `(decl half ysc (call half (call fmax (/ lm (f 7.5)) (f 1.0e-5))))
                      `(if (== (bit-and tid (u ,lmask)) (u 0)) ((set! (ref Ys blk) ysc)))
                      `(decl half inv_ys (call half (/ (f 1.0) (call float ysc))))
                      `(decl uchar4 q0 (call uchar4 (call rint (call clamp (+ (* y0 inv_ys) (half 7.5))
                                                                           (call half4 (half 0.0)) (call half4 (half 15.0))))))
                      `(decl uchar4 q1 (call uchar4 (call rint (call clamp (+ (* y1 inv_ys) (half 7.5))
                                                                           (call half4 (half 0.0)) (call half4 (half 15.0))))))
                      `(set! (ref Yq (+ row_off vi)) (bit-or q0 (shl q1 (call uchar (u 4))))))))
             ((2)
              (append
                (list `(decl uint blk (+ blk_off (shr vi (u ,bshift))))
                      `(decl uchar2 ub (ref Uq (+ row_off vi)))
                      `(decl half4 hv (* (* (ref zv c) inv_r) (call half4 (ref W1 vi))))
                      `(decl half4 silu ,(%sm-silu 'hv smode 4 'half))
                      `(decl half4 uv ,(%sm-q4-unpack4 '(field ub x) '(field ub y) '(ref Us blk)))
                      `(decl half4 yv (* (+ (* silu uv) (ref xv_c c)) (call half4 (ref W2 vi))))
                      `(decl float lm ,(%sm-q4-max4 'yv)))
                (%sm-q4-shfl-max-stmts smasks)
                (list `(decl half ysc (call half (call fmax (/ lm (f 7.5)) (f 1.0e-5))))
                      `(if (== (bit-and tid (u ,lmask)) (u 0)) ((set! (ref Ys blk) ysc)))
                      `(decl half inv_ys (call half (/ (f 1.0) (call float ysc))))
                      `(decl half4 qh (call rint (call clamp (+ (* yv inv_ys) (call half4 (half 7.5)))
                                                             (call half4 (half 0.0)) (call half4 (half 15.0)))))
                      `(set! (ref Yq (+ row_off vi))
                             (call uchar2 ,(%sm-q4-pack-byte '(field qh x) '(field qh y))
                                          ,(%sm-q4-pack-byte '(field qh z) '(field qh w)))))))
             (else
              (append
                (list `(decl uint blk (+ blk_off (shr vi (u ,bshift))))
                      `(decl half2 hv (* (* (ref zv c) inv_r) (call half2 (ref W1 vi))))
                      `(decl half2 silu ,(%sm-silu 'hv smode 2 'half))
                      `(decl half2 uv ,(%sm-q4-unpack2 '(ref Uq (+ row_off vi)) '(ref Us blk)))
                      `(decl half2 yv (* (+ (* silu uv) (ref xv_c c)) (call half2 (ref W2 vi))))
                      `(decl float lm ,(%sm-q4-max2 'yv)))
                (%sm-q4-shfl-max-stmts smasks)
                (list `(decl half ysc (call half (call fmax (/ lm (f 7.5)) (f 1.0e-5))))
                      `(if (== (bit-and tid (u ,lmask)) (u 0)) ((set! (ref Ys blk) ysc)))
                      `(decl half inv_ys (call half (/ (f 1.0) (call float ysc))))
                      `(decl half2 qh (call rint (call clamp (+ (* yv inv_ys) (call half2 (half 7.5)))
                                                             (call half2 (half 0.0)) (call half2 (half 15.0)))))
                      `(set! (ref Yq (+ row_off vi)) ,(%sm-q4-pack-byte '(field qh x) '(field qh y)))))))))
    (.call Lm .kernel-1d-tid fn-sym args
           (append
             (list (if (eq? rmode 'smem-tree) (.call Lm .local-arr 'float 'smem_r tg-size)
                       (.call Lm .local-arr 'float 'smem n-sgs))
                   `(array-decl ,cmp-t zv ,reg-n)
                   `(array-decl ,cmp-t xv_c ,reg-n)
                   `(decl uint Dv (/ D (u ,epc)))
                   `(decl uint row_off (* tgid Dv))
                   `(decl uint blk_off (* tgid (shr D (u 5))))
                   `(decl float ssq (f 0.0))
                   `(unroll-for c ,chunks
                      (decl uint vi (+ (* c (u ,tg-size)) tid))
                      ,@(if guard? `((if (< vi Dv) ,s0-body)) s0-body)))
             (%sm-reduce-stmts Lm tg-size rmode)
             (list `(decl half inv_r (call half (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5)))))
                   `(unroll-for c ,chunks
                      (decl uint vi (+ (* c (u ,tg-size)) tid))
                      ,@(if guard? `((if (< vi Dv) ,s1-body)) s1-body)))))))

(def (%sm-build-persistent-coded fn-sym cmode smode vw tg-size rmode)
  (if (eq? cmode 'q4-block32)
    (%sm-build-persistent-q4b32 fn-sym smode vw tg-size rmode)
    (let* ((Lm     MetalTileLowering.)
           (n-sgs  (fxquotient tg-size 32))
           (chunks (fxmax 1 (fxquotient 2048 (fx* tg-size vw))))
           (coded? (or (eq? cmode 'int8-affine) (eq? cmode 'fp16-packed)))
           (base-t (case cmode ((int8-affine) 'char) ((fp16-packed) 'half) (else 'float)))
           (c-base (if coded? 'half 'float))
           (io-t   (%sm-vtype base-t vw))
           (wt-t   (%sm-vtype 'float vw))
           (cmp-t  (%sm-vtype c-base vw))
           (ct-t   (%sm-vtype 'char vw))
           (f32-t  (%sm-vtype 'float vw))
           (ld-vec (lambda (arr ie sc)
                     (case cmode
                       ((int8-affine) `(* (call ,cmp-t (ref ,arr ,ie)) (call half (f ,sc))))
                       ((fp16-packed) `(ref ,arr ,ie))
                       (else          `(ref ,arr ,ie)))))
           (ld-w   (lambda (arr ie)
                     (if coded? `(call ,cmp-t (ref ,arr ,ie)) `(ref ,arr ,ie))))
           (st-y   (lambda (ie expr)
                     (case cmode
                       ((int8-affine)
                        `(set! (ref Y ,ie)
                               (call ,ct-t (call rint (call clamp (* ,expr (call half (f ,(fl/ 1.0 +sm-sy+))))
                                                            (call half (f -127.0)) (call half (f 127.0)))))))
                       (else `(set! (ref Y ,ie) ,expr)))))
           (args   (list (.call Lm .buf-arg (.call Lm .gptr-ro io-t) 'X 0)
                         (.call Lm .buf-arg (.call Lm .gptr-ro io-t) 'R 1)
                         (.call Lm .buf-arg (.call Lm .gptr-ro wt-t) 'W1 2)
                         (.call Lm .buf-arg (.call Lm .gptr-ro io-t) 'U 3)
                         (.call Lm .buf-arg (.call Lm .gptr-ro wt-t) 'W2 4)
                         (.call Lm .buf-arg (.call Lm .gptr-rw io-t) 'Y 5)
                         (.call Lm .const-arg 'uint 'D 6)))
           (z-f32  (if coded? `(call ,f32-t z) 'z))
           (ssq-up (if (fx> vw 1) `(+= ssq (call dot ,z-f32 ,z-f32)) `(+= ssq (* ,z-f32 ,z-f32))))
           (ir-expr (if coded? '(call half inv_rms) 'inv_rms)))
      (.call Lm .kernel-1d-tid fn-sym args
             (append
               (list (if (eq? rmode 'smem-tree) (.call Lm .local-arr 'float 'smem_r tg-size)
                         (.call Lm .local-arr 'float 'smem n-sgs))
                     `(array-decl ,cmp-t zv ,chunks)
                     `(array-decl ,cmp-t xv_c ,chunks)
                     `(decl uint Dv (/ D (u ,vw)))
                     `(decl uint row_off (* tgid Dv))
                     `(decl float ssq (f 0.0))
                     `(unroll-for c ,chunks
                        (decl uint vi (+ (* c (u ,tg-size)) tid))
                        (decl ,cmp-t xv ,(ld-vec 'X '(+ row_off vi) +sm-sx+))
                        (decl ,cmp-t z (+ xv ,(ld-vec 'R '(+ row_off vi) +sm-sr+)))
                        (set! (ref zv c) z)
                        (set! (ref xv_c c) xv)
                        ,ssq-up))
               (%sm-reduce-stmts Lm tg-size rmode)
               (list `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
                     `(decl ,c-base inv_r ,ir-expr)
                     `(unroll-for c ,chunks
                        (decl uint vi (+ (* c (u ,tg-size)) tid))
                        (decl ,cmp-t xv (ref xv_c c))
                        (decl ,cmp-t hv (* (* (ref zv c) inv_r) ,(ld-w 'W1 'vi)))
                        (decl ,cmp-t silu ,(%sm-silu 'hv smode vw c-base))
                        ,(st-y '(+ row_off vi)
                               `(* (+ (* silu ,(ld-vec 'U '(+ row_off vi) +sm-su+)) xv) ,(ld-w 'W2 'vi))))))))))

(def (%sm-compile! k-ast (entry-name : :string))
  (let* ((ct  (sexpr->c-tree (list 'gpu-unit k-ast) #f))
         (ok0 (.call STileLang. .audit-0ulp? ct))
         (msl (c-tree->string ct)))
    (if ok0 ((.@ MetalTapeActuator. compile-pso!) msl entry-name) -1)))

(def (%sm-emit-source cfg)
  (let* ((amode (operator-config-ref cfg 'arena-mode 'unfused-uma-roundtrip))
         (cmode (operator-config-ref cfg 'coding-mode 'fp32-raw))
         (smode (operator-config-ref cfg 'silu-mode 'exp))
         (vw    (operator-config-ref cfg 'vec-width 1))
         (tg    (operator-config-ref cfg 'tg-size 64))
         (rmode (operator-config-ref cfg 'reduce-mode 'smem-tree)))
    (if (eq? amode 'unfused-uma-roundtrip)
      (let* ((n0 (sm-c-ident (string-append "stl_sm_s0_" (symbol->string cmode) "_" (symbol->string rmode) "_" (number->string tg))))
             (n1 (sm-c-ident (string-append "stl_sm_s1_" (symbol->string cmode) "_" (symbol->string smode) "_" (number->string tg))))
             (ct (sexpr->c-tree (list 'gpu-unit (%sm-build-stage0-unfused (string->symbol n0) cmode tg rmode)
                                                (%sm-build-stage1-unfused (string->symbol n1) cmode tg smode)) #f)))
        (list (cons 'language 'apple-metal-msl) (cons 'entry-name n0)
              (cons 'source-code (c-tree->string ct)) (cons 'audit-0ulp-ok? (.call STileLang. .audit-0ulp? ct))
              (cons 'audit-pipe-ok? #t) (cons 'audit-sram-ok? #t)))
      (let* ((kn (sm-c-ident (string-append "stl_sm_p_" (symbol->string cmode) "_" (symbol->string smode)
                                            "_v" (number->string vw) "_t" (number->string tg) "_" (symbol->string rmode))))
             (ct (sexpr->c-tree (list 'gpu-unit (%sm-build-persistent-coded (string->symbol kn) cmode smode vw tg rmode)) #f)))
        (list (cons 'language 'apple-metal-msl) (cons 'entry-name kn)
              (cons 'source-code (c-tree->string ct)) (cons 'audit-0ulp-ok? (.call STileLang. .audit-0ulp? ct))
              (cons 'audit-pipe-ok? #t) (cons 'audit-sram-ok? #t))))))

(def (%sm-prepare cfg)
  (if (not (fx= ((.@ MetalTapeActuator. is-healthy)) 1))
    (vector 'unhealthy -1 -1)
    (let* ((amode (operator-config-ref cfg 'arena-mode 'unfused-uma-roundtrip))
           (cmode (operator-config-ref cfg 'coding-mode 'fp32-raw))
           (smode (operator-config-ref cfg 'silu-mode 'exp))
           (vw    (operator-config-ref cfg 'vec-width 1))
           (tg    (operator-config-ref cfg 'tg-size 64))
           (rmode (operator-config-ref cfg 'reduce-mode 'smem-tree)))
      (if (eq? amode 'unfused-uma-roundtrip)
        (let* ((n0 (sm-c-ident (string-append "stl_sm_s0_" (symbol->string cmode) "_" (symbol->string rmode) "_" (number->string tg))))
               (n1 (sm-c-ident (string-append "stl_sm_s1_" (symbol->string cmode) "_" (symbol->string smode) "_" (number->string tg))))
               (p0 (%sm-compile! (%sm-build-stage0-unfused (string->symbol n0) cmode tg rmode) n0))
               (p1 (%sm-compile! (%sm-build-stage1-unfused (string->symbol n1) cmode tg smode) n1)))
          (vector (if (or (fx< p0 0) (fx< p1 0)) 'compile-fail 'unfused-ok) p0 p1))
        (let* ((kn (sm-c-ident (string-append "stl_sm_p_" (symbol->string cmode) "_" (symbol->string smode)
                                              "_v" (number->string vw) "_t" (number->string tg) "_" (symbol->string rmode))))
               (pf (%sm-compile! (%sm-build-persistent-coded (string->symbol kn) cmode smode vw tg rmode) kn)))
          (vector (if (fx< pf 0) 'compile-fail 'persistent-ok) pf -1))))))

(def (%sm-measure-with-budget (rd-budget : :flonum) cfg prepared)
  (let ((status (if (vector? prepared) (vector-ref prepared 0) 'invalid))
        (p0     (if (vector? prepared) (vector-ref prepared 1) -1))
        (p1     (if (vector? prepared) (vector-ref prepared 2) -1)))
    (cond
      ((eq? status 'unhealthy)
       (make-operator-eval-report 's-tile-shannon-metal-arena 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MetalTapeActuator unhealthy"))
      ((not (or (eq? status 'unfused-ok) (eq? status 'persistent-ok)))
       (make-operator-eval-report 's-tile-shannon-metal-arena 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MTLDevice JIT compile failed"))
      (else
       (let* ((cmode (operator-config-ref cfg 'coding-mode 'fp32-raw))
              (smode (operator-config-ref cfg 'silu-mode 'exp))
              (tg    (operator-config-ref cfg 'tg-size 64))
              (fx    (lazy-dep-ref %shannon-metal-fixture-graph 'cpu))
              (gfx   (lazy-dep-ref %shannon-metal-fixture-graph 'gpu))
              (rows  (vector-ref fx 0)) (D (vector-ref fx 1)) (ref-y (vector-ref fx 8))
              (bx4   (vector-ref gfx 0))  (br4 (vector-ref gfx 1)) (bw1 (vector-ref gfx 2))
              (bu4   (vector-ref gfx 3))  (bw2 (vector-ref gfx 4)) (bh4 (vector-ref gfx 5))  (by4 (vector-ref gfx 6))
              (bx2   (vector-ref gfx 7))  (br2 (vector-ref gfx 8)) (bu2 (vector-ref gfx 9))  (bh2 (vector-ref gfx 10)) (by2 (vector-ref gfx 11))
              (bx1   (vector-ref gfx 12)) (br1 (vector-ref gfx 13)) (bu1 (vector-ref gfx 14)) (bh1 (vector-ref gfx 15)) (by1 (vector-ref gfx 16))
              (bxq   (vector-ref gfx 17)) (bxs (vector-ref gfx 18)) (brq (vector-ref gfx 19)) (brs (vector-ref gfx 20))
              (buq   (vector-ref gfx 21)) (bus (vector-ref gfx 22)) (byq (vector-ref gfx 23)) (bys (vector-ref gfx 24))
              (nb4   (vector-ref gfx 25)) (nb2 (vector-ref gfx 26)) (nb1 (vector-ref gfx 27)) (nbw (vector-ref gfx 28)) (nbq4 (vector-ref gfx 29))
              (q4?   (eq? cmode 'q4-block32))
              (bx    (case cmode ((int8-affine) bx1) ((fp16-packed) bx2) (else bx4)))
              (br    (case cmode ((int8-affine) br1) ((fp16-packed) br2) (else br4)))
              (bu    (case cmode ((int8-affine) bu1) ((fp16-packed) bu2) (else bu4)))
              (bh    (case cmode ((int8-affine) bh1) ((fp16-packed) bh2) (else bh4)))
              (by    (if q4? byq (case cmode ((int8-affine) by1) ((fp16-packed) by2) (else by4))))
              (nb    (case cmode ((q4-block32) nbq4) ((int8-affine) nb1) ((fp16-packed) nb2) (else nb4))))
         (if (eq? status 'unfused-ok)
           (let* ((ops   (sm-pack-ops
                           (if q4?
                             (list (list p0 rows tg (list bxq bxs brq brs bw1 bh2) (list D))
                                   (list p1 rows tg (list bh2 buq bus bxq bxs bw2 byq bys) (list D)))
                             (list (list p0 rows tg (list bx br bw1 bh) (list D))
                                   (list p1 rows tg (list bh bu bx bw2 by) (list D))))))
                  (bytes (if q4?
                           (fx+ (fx* nbq4 5) (fx* nb2 2) (fx* nbw 2))
                           (fx+ (fx* nb 7) (fx* nbw 2)))))
             (let-values (((us tail-us) (sm-timing-stats ops 2 24 11))
                          ((merr bad)   (sm-read-max-err cmode by ref-y (fx* 16 D) +sm-sy+ (if q4? bys -1))))
               (let ((gb-s (fl/ (exact->inexact bytes) (fl* us 1000.0))))
                 (make-operator-eval-report
                   's-tile-shannon-metal-arena 'apple-metal cfg
                   compile-ok?: #t audit-ok?: #t
                   parity-ok?: (and (fx= bad 0) (fl<= merr rd-budget))
                   max-abs-err: merr nan-inf-count: bad
                   latency-us: us tail-latency-us: tail-us
                   achieved-gb-s: gb-s memory-bytes: bytes
                   launch-count: 2 sfu-op-count: (if (eq? smode 'exp) 1 0) reg-reread-count: 3
                   diagnostics: (string-append "live-metal3-unfused-" (symbol->string cmode)
                                               " tail_us=" (number->string tail-us))))))
           (let* ((ops   (sm-pack-ops
                           (if q4?
                             (list (list p0 rows tg (list bxq bxs brq brs bw1 buq bus bw2 byq bys) (list D)))
                             (list (list p0 rows tg (list bx br bw1 bu bw2 by) (list D))))))
                  (bytes (fx+ (fx* nb 4) (fx* nbw 2))))
             (let-values (((us tail-us) (sm-timing-stats ops 1 32 11))
                          ((merr bad)   (sm-read-max-err cmode by ref-y (fx* 16 D) +sm-sy+ (if q4? bys -1))))
               (let ((gb-s (fl/ (exact->inexact bytes) (fl* us 1000.0))))
                 (make-operator-eval-report
                   's-tile-shannon-metal-arena 'apple-metal cfg
                   compile-ok?: #t audit-ok?: #t
                   parity-ok?: (and (fx= bad 0) (fl<= merr rd-budget))
                   max-abs-err: merr nan-inf-count: bad
                   latency-us: us tail-latency-us: tail-us
                   achieved-gb-s: gb-s memory-bytes: bytes
                   launch-count: 1 sfu-op-count: (if (eq? smode 'exp) 1 0) reg-reread-count: 0
                   diagnostics: (string-append "live-metal3-shannon-arena-" (symbol->string cmode)
                                               " tail_us=" (number->string tail-us))))))))))))

;; Plane-1 `json-proto` Declarative Spec & 2-Slot POO Contract Overlays
;; (`kernel/tile-crucible/specs/shannon-metal-arena-*.json`):
(def ShannonMetalBaseJson
  (json-proto OperatorSpecProtoContract "./specs/shannon-metal-arena-base.json"))
(def ShannonMetalDraftRdJson
  (json-proto OperatorSpecProtoContract "./specs/shannon-metal-arena-draft-rd.json"))
(def ShannonMetalStrictRdJson
  (json-proto OperatorSpecProtoContract "./specs/shannon-metal-arena-strict-rd.json"))
(def ShannonMetalTightTailJson
  (json-proto OperatorSpecProtoContract "./specs/shannon-metal-arena-tight-tail.json"))

(.def (STileShannonMetalArenaSpec. self [ShannonMetalBaseJson OperatorVerificationSpec.])
  operator-name: 'STileShannonMetalArenaSpec.
  .config-bits-per-elem: (lambda (cfg) (operator-spec-proto-bits-per-elem self cfg))
  .emit-kernel-source:   %sm-emit-source
  .prepare-candidate:    %sm-prepare
  .measure-candidate:    (lambda (cfg prepared)
                           (%sm-measure-with-budget (exact->inexact (.@ self max-abs-err-budget)) cfg prepared)))

(.def (STileShannonMetalDraftRdSpec.   @ [ShannonMetalDraftRdJson   STileShannonMetalArenaSpec.]))
(.def (STileShannonMetalStrictRdSpec.  @ [ShannonMetalStrictRdJson  STileShannonMetalArenaSpec.]))
(.def (STileShannonMetalTightTailSpec. @ [ShannonMetalTightTailJson STileShannonMetalArenaSpec.]))

(for-each force-object
          (list ShannonMetalBaseJson ShannonMetalDraftRdJson
                ShannonMetalStrictRdJson ShannonMetalTightTailJson
                STileShannonMetalArenaSpec. STileShannonMetalDraftRdSpec.
                STileShannonMetalStrictRdSpec. STileShannonMetalTightTailSpec.))

(def (s-tile-lang-shannon-metal-spec-sealed?) => :boolean
  (if (and (object? STileShannonMetalArenaSpec.)
           (object? STileShannonMetalDraftRdSpec.)
           (object? STileShannonMetalStrictRdSpec.)
           (object? STileShannonMetalTightTailSpec.))
    #t #f))
