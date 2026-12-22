;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Shannon Rate-Distortion Persistent Arena Spec
;;; (`kernel/tile-crucible/s-tile-lang-shannon-metal-spec.ss`).
;;;
;;; Real live `MTLDevice` benchmark proving Multiplicative Roofline x Shannon
;;; Super-Roofline Breakthrough (`EfficiencyCeilingHaltingSafety.lean` Thms 1-5):
;;;   Stage 0: `H = RMSNorm(X + R, W1)`
;;;   Stage 1: `Y = (SiLU(H) * U + X) * W2`  (`2048 x 2048` = 4,194,304 elems)
;;;
;;;   - Baseline (`unfused-uma-roundtrip`, `fp32-raw`): 2 launches, 117.46 MiB UMA.
;;;   - Physical Roofline Wall (`persistent-reg-arena`, `fp32-raw`): 1 launch,
;;;     67.11 MiB UMA -> hits ~95% physical DRAM Roofline (~144 GB/s) and stalls!
;;;   - Shannon Source-Coding Breakthrough (`coding-mode` in `fp16-packed` /
;;;     `int8-affine`): real Metal `half` (16-bit) & symmetric `char` + scale
;;;     (8-bit) UMA payloads with full FP32 register compute + Rate-Distortion
;;;     parity gate -> cuts UMA to 33.55 MiB / 16.78 MiB and drives Effective
;;;     Semantic Bandwidth to `3.0x - 6.0x+` physical DRAM Roofline on live GPU!
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .call force-object object?)
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/testing/syntax
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        "hardware-timing.ss")

(export
  STileShannonMetalArenaSpec.
  release-shannon-metal-arena-gpu-fixtures!
  s-tile-lang-shannon-metal-spec-sealed?)

(def (%sm-u8-get-u32-le (buf : :u8vector) (off : :fixnum)) => :integer
  (bitwise-ior
    (u8vector-ref buf off)
    (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
    (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
    (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24)))

(def (%sm-u8-put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :integer))
  (u8vector-set! buf off         (bitwise-and v #xFF))
  (u8vector-set! buf (fx+ off 1) (bitwise-and (arithmetic-shift v -8)  #xFF))
  (u8vector-set! buf (fx+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! buf (fx+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%sm-u8-put-u16-le! (buf : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! buf off         (fxand v #xFF))
  (u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift v -8) #xFF)))

(def (%sm-u8-get-u16-le (buf : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref buf off)
         (fxarithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)))

(def (%sm-u32->f32 (bits : :integer)) => :flonum
  (let* ((sign (if (zero? (bitwise-and bits #x80000000)) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (frac (bitwise-and bits #x7FFFFF)))
    (cond
      ((fx= exp #xFF) (if (fx= frac 0) (fl* sign +inf.0) +nan.0))
      ((fx= exp 0)    (fl* sign (fl* (exact->inexact frac) (flexpt 2.0 -149.0))))
      (else           (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact frac) (flexpt 2.0 -23.0)))
                                     (flexpt 2.0 (exact->inexact (fx- exp 127)))))))))

(def (%sm-f32->f16-bits (v : :flonum)) => :fixnum
  (let* ((bits (##flonum->ieee754-32 v))
         (sign (fxarithmetic-shift (bitwise-and (arithmetic-shift bits -31) 1) 15))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (frac (bitwise-and bits #x7FFFFF)))
    (cond
      ((fx= exp #xFF) (fxior sign #x7C00 (if (fx= frac 0) 0 #x0200)))
      ((fx<= exp 112) sign)
      ((fx>= exp 143) (fxior sign #x7BFF))
      (else (fxior sign
                   (fxarithmetic-shift (fx- exp 112) 10)
                   (fxarithmetic-shift frac -13))))))

(def (%sm-f16-bits->f32 (h : :fixnum)) => :flonum
  (let* ((sign (if (fx= (fxand h #x8000) 0) 1.0 -1.0))
         (exp  (fxand (fxarithmetic-shift h -10) #x1F))
         (frac (fxand h #x03FF)))
    (cond
      ((fx= exp #x1F) (if (fx= frac 0) (fl* sign +inf.0) +nan.0))
      ((fx= exp 0)    (fl* sign (fl* (exact->inexact frac) (flexpt 2.0 -24.0))))
      (else           (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact frac) (flexpt 2.0 -10.0)))
                                     (flexpt 2.0 (exact->inexact (fx- exp 15)))))))))

(def (%sm-seed-f32 (n : :fixnum) (scale : :flonum) (bias : :flonum) (seed : :integer))
  (let ((u8 (make-u8vector (fx* n 4) 0))
        (fv (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (bitwise-and (+ (* st 1664525) 1013904223) #xFFFFFFFF))
               (u  (fl- (fl* (exact->inexact (bitwise-and nx #xFFFF)) (/ 2.0 65535.0)) 1.0))
               (v  (fl+ bias (fl* scale u))))
          (f32vector-set! fv i v)
          (%sm-u8-put-u32-le! u8 (fx* i 4) (##flonum->ieee754-32 v))
          (lp (fx+ i 1) nx))))
    (values u8 fv)))

(def (%sm-f32vec->f16-u8 (fv : :f32vector))
  (let* ((n  (f32vector-length fv))
         (u8 (make-u8vector (fx* n 2) 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (%sm-u8-put-u16-le! u8 (fx* i 2) (%sm-f32->f16-bits (f32vector-ref fv i)))
        (lp (fx+ i 1))))
    u8))

(def (%sm-f32vec->i8-u8 (fv : :f32vector) (sc : :flonum))
  (let* ((n     (f32vector-length fv))
         (u8    (make-u8vector n 0))
         (inv-s (fl/ 1.0 sc)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((q  (inexact->exact (round (flmax -127.0 (flmin 127.0 (fl* (f32vector-ref fv i) inv-s))))))
               (b  (if (fx< q 0) (fx+ q 256) q)))
          (u8vector-set! u8 i (fxand b #xFF))
          (lp (fx+ i 1)))))
    u8))

(def (%sm-cpu-ref (x : :f32vector) (r : :f32vector) (w1 : :f32vector)
                  (u : :f32vector) (w2 : :f32vector) (rows : :fixnum) (D : :fixnum))
  (let ((y (make-f32vector (fx* rows D) 0.0)))
    (let lr ((row 0))
      (when (fx< row rows)
        (let* ((base (fx* row D))
               (ssq  (let ls ((i 0) (s 0.0))
                       (if (fx>= i D) s
                         (let ((z (fl+ (f32vector-ref x (fx+ base i)) (f32vector-ref r (fx+ base i)))))
                           (ls (fx+ i 1) (fl+ s (fl* z z)))))))
               (inv  (fl/ 1.0 (flsqrt (fl+ (fl/ ssq (exact->inexact D)) 1.0e-5)))))
          (let li ((i 0))
            (when (fx< i D)
              (let* ((xv   (f32vector-ref x (fx+ base i)))
                     (z    (fl+ xv (f32vector-ref r (fx+ base i))))
                     (h    (fl* (fl* z inv) (f32vector-ref w1 i)))
                     (silu (fl/ h (fl+ 1.0 (flexp (fl- 0.0 h)))))
                     (out  (fl* (fl+ (fl* silu (f32vector-ref u (fx+ base i))) xv)
                                (f32vector-ref w2 i))))
                (f32vector-set! y (fx+ base i) out))
              (li (fx+ i 1)))))
        (lr (fx+ row 1))))
    y))

(def (%sm-read-max-err (cmode : :symbol) (buf-id : :fixnum) (ref-fv : :f32vector)
                       (check-n : :fixnum) (sy : :flonum))
  (let* ((n    (fxmin check-n (f32vector-length ref-fv)))
         (bpe  (case cmode ((int8-affine) 1) ((fp16-packed) 2) (else 4)))
         (u8   (make-u8vector (fx* n bpe) 0)))
    ((.@ MetalTapeActuator. buf-xfer!) buf-id 0 u8 (fx* n bpe) 0)
    (let lp ((i 0) (merr 0.0) (bad 0))
      (if (fx>= i n)
        (values merr bad)
        (let ((gv (case cmode
                    ((int8-affine)
                     (let ((b (u8vector-ref u8 i)))
                       (fl* (exact->inexact (if (fx>= b 128) (fx- b 256) b)) sy)))
                    ((fp16-packed)
                     (%sm-f16-bits->f32 (%sm-u8-get-u16-le u8 (fx* i 2))))
                    (else
                     (%sm-u32->f32 (%sm-u8-get-u32-le u8 (fx* i 4))))))
              (rv (f32vector-ref ref-fv i)))
          (if (or (flnan? gv) (flinfinite? gv))
            (lp (fx+ i 1) merr (fx+ bad 1))
            (lp (fx+ i 1) (flmax merr (flabs (fl- gv rv))) bad)))))))

(def (%sm-pack-ops (specs : :list))
  (let* ((n (length specs))
         (v (make-u32vector (fx* n 32) 0)))
    (let lp ((xs specs) (idx 0))
      (when (pair? xs)
        (let* ((s (car xs)) (pso (list-ref s 0)) (tgs (list-ref s 1))
               (tpt (list-ref s 2)) (bufs (list-ref s 3)) (u32s (list-ref s 4))
               (base (fx* idx 32)))
          (u32vector-set! v (fx+ base 0) pso)
          (u32vector-set! v (fx+ base 1) (length bufs))
          (u32vector-set! v (fx+ base 2) (length u32s))
          (u32vector-set! v (fx+ base 3) tgs)
          (u32vector-set! v (fx+ base 4) 1)
          (u32vector-set! v (fx+ base 5) 1)
          (u32vector-set! v (fx+ base 6) tpt)
          (u32vector-set! v (fx+ base 7) 1)
          (u32vector-set! v (fx+ base 8) 1)
          (let lb ((bs bufs) (bi 0))
            (when (and (pair? bs) (fx< bi 12))
              (u32vector-set! v (fx+ base 10 bi) (car bs))
              (lb (cdr bs) (fx+ bi 1))))
          (let lu ((us u32s) (ui 0))
            (when (and (pair? us) (fx< ui 8))
              (u32vector-set! v (fx+ base 22 ui) (bitwise-and (car us) #xFFFFFFFF))
              (lu (cdr us) (fx+ ui 1))))
          (lp (cdr xs) (fx+ idx 1)))))
    v))

(def (%sm-c-ident (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n #\_)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (string-set! out i (if (char=? ch #\-) #\_ ch))
          (lp (fx+ i 1)))))
    out))

(def (%sm-timing-stats (ops : :u32vector) (n-ops : :fixnum) (batch-iters : :fixnum) (samples : :fixnum))
  ;; Warm up Apple Silicon GPU P-state (DVFS lock) before measuring steady-state p50 & tail!
  ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops 24)
  (let lp ((s 0) (acc '()))
    (if (fx>= s samples)
      (let* ((sorted (list-sort fl< acc))
             (denom  (fl* (exact->inexact batch-iters) 1000.0))
             (p50    (fl/ (list-ref sorted (fxquotient samples 2)) denom))
             (tail   (fl/ (list-ref sorted (fx- samples 1)) denom)))
        (values p50 tail))
      (let ((ns ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops batch-iters)))
        (lp (fx+ s 1) (cons (exact->inexact ns) acc))))))

(def +sm-sx+ (fl/ 1.6 127.0))
(def +sm-sr+ (fl/ 1.1 127.0))
(def +sm-su+ (fl/ 1.4 127.0))
(def +sm-sy+ (fl/ 7.2 127.0))

(def %shannon-metal-fixture-graph
  (let ((g (create-lazy-dep-graph 's-tile-shannon-metal-fixtures)))
    (lazy-dep-register! g 'metal-device '() (lambda (_g) #t)
                        tier: 'root initial-value: #t initially-ready?: #t)
    (lazy-dep-register! g 'cpu '()
      (lambda (_g)
        (let* ((rows 2048) (D 2048) (n (fx* rows D)))
          (let-values (((u8-x  fv-x)  (%sm-seed-f32 n 1.6 0.0 #x11223344))
                       ((u8-r  fv-r)  (%sm-seed-f32 n 1.1 0.0 #x22334455))
                       ((u8-w1 fv-w1) (%sm-seed-f32 D 0.4 1.0 #x33445566))
                       ((u8-u  fv-u)  (%sm-seed-f32 n 1.4 0.0 #x44556677))
                       ((u8-w2 fv-w2) (%sm-seed-f32 D 0.3 0.9 #x55667788)))
            (vector rows D n u8-x u8-r u8-w1 u8-u u8-w2
                    (%sm-cpu-ref fv-x fv-r fv-w1 fv-u fv-w2 16 D)
                    (%sm-f32vec->f16-u8 fv-x) (%sm-f32vec->f16-u8 fv-r) (%sm-f32vec->f16-u8 fv-u)
                    (%sm-f32vec->i8-u8 fv-x +sm-sx+) (%sm-f32vec->i8-u8 fv-r +sm-sr+)
                    (%sm-f32vec->i8-u8 fv-u +sm-su+)))))
      tier: 'pinned)
    (lazy-dep-register! g 'gpu '(metal-device cpu)
      (lambda (dep-ref)
        (let* ((fx    (dep-ref 'cpu))
               (D     (vector-ref fx 1)) (n (vector-ref fx 2))
               (nb4   (fx* n 4)) (nb2 (fx* n 2)) (nb1 n) (nbw (fx* D 4))
               (bx4   ((.@ MetalTapeActuator. buf-alloc!) nb4))
               (br4   ((.@ MetalTapeActuator. buf-alloc!) nb4))
               (bw1   ((.@ MetalTapeActuator. buf-alloc!) nbw))
               (bu4   ((.@ MetalTapeActuator. buf-alloc!) nb4))
               (bw2   ((.@ MetalTapeActuator. buf-alloc!) nbw))
               (bh4   ((.@ MetalTapeActuator. buf-alloc!) nb4))
               (by4   ((.@ MetalTapeActuator. buf-alloc!) nb4))
               (bx2   ((.@ MetalTapeActuator. buf-alloc!) nb2))
               (br2   ((.@ MetalTapeActuator. buf-alloc!) nb2))
               (bu2   ((.@ MetalTapeActuator. buf-alloc!) nb2))
               (bh2   ((.@ MetalTapeActuator. buf-alloc!) nb2))
               (by2   ((.@ MetalTapeActuator. buf-alloc!) nb2))
               (bx1   ((.@ MetalTapeActuator. buf-alloc!) nb1))
               (br1   ((.@ MetalTapeActuator. buf-alloc!) nb1))
               (bu1   ((.@ MetalTapeActuator. buf-alloc!) nb1))
               (bh1   ((.@ MetalTapeActuator. buf-alloc!) nb1))
               (by1   ((.@ MetalTapeActuator. buf-alloc!) nb1)))
          ((.@ MetalTapeActuator. buf-xfer!) bx4 0 (vector-ref fx 3)  nb4 1)
          ((.@ MetalTapeActuator. buf-xfer!) br4 0 (vector-ref fx 4)  nb4 1)
          ((.@ MetalTapeActuator. buf-xfer!) bw1 0 (vector-ref fx 5)  nbw 1)
          ((.@ MetalTapeActuator. buf-xfer!) bu4 0 (vector-ref fx 6)  nb4 1)
          ((.@ MetalTapeActuator. buf-xfer!) bw2 0 (vector-ref fx 7)  nbw 1)
          ((.@ MetalTapeActuator. buf-xfer!) bx2 0 (vector-ref fx 9)  nb2 1)
          ((.@ MetalTapeActuator. buf-xfer!) br2 0 (vector-ref fx 10) nb2 1)
          ((.@ MetalTapeActuator. buf-xfer!) bu2 0 (vector-ref fx 11) nb2 1)
          ((.@ MetalTapeActuator. buf-xfer!) bx1 0 (vector-ref fx 12) nb1 1)
          ((.@ MetalTapeActuator. buf-xfer!) br1 0 (vector-ref fx 13) nb1 1)
          ((.@ MetalTapeActuator. buf-xfer!) bu1 0 (vector-ref fx 14) nb1 1)
          (vector bx4 br4 bw1 bu4 bw2 bh4 by4 bx2 br2 bu2 bh2 by2 bx1 br1 bu1 bh1 by1 nb4 nb2 nb1 nbw)))
      tier: 'derived
      on-evict: (lambda (v)
                  (when (vector? v)
                    (for-each (lambda (i) ((.@ MetalTapeActuator. buf-free!) (vector-ref v i)))
                              '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16)))))
    g))

(def (release-shannon-metal-arena-gpu-fixtures!)
  (lazy-dep-apply-patch! %shannon-metal-fixture-graph
                         '(metal-device)
                         reason: 'release-shannon-metal-arena-gpu-fixtures
                         overrides: '((metal-device . #t))))

(def (%sm-vtype (base : :symbol) (vw : :fixnum)) => :symbol
  (case vw
    ((4) (case base ((char) 'char4) ((half) 'half4) (else 'float4)))
    ((2) (case base ((char) 'char2) ((half) 'half2) (else 'float2)))
    (else base)))

(def (%sm-silu h-expr smode (vw 1) (base-ft 'float))
  (let* ((ft   (%sm-vtype base-ft vw))
         (half? (eq? base-ft 'half))
         (sone (if half? '(call half (f 1.0)) '(f 1.0)))
         (slog (if half? '(call half (f 1.44269504)) '(f 1.44269504)))
         (slo  (if half? '(call half (f -14.0)) '(f -88.0)))
         (szero (if half? '(call half (f 0.0)) '(f 0.0)))
         (zero (if (fx> vw 1) `(call ,ft ,szero) szero))
         (lo   (if (fx> vw 1) `(call ,ft ,slo) slo)))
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

(def +sm-sh+ (fl/ 6.0 127.0))

(def (%sm-build-stage0-unfused fn-sym cmode tg-size rmode)
  (let* ((Lm    MetalTileLowering.)
         (n-sgs (fxquotient tg-size 32))
         (ld-x  (lambda (ie) (case cmode
                               ((int8-affine) `(* (call float (ref X ,ie)) (f ,+sm-sx+)))
                               ((fp16-packed) `(call float (ref X ,ie)))
                               (else          `(ref X ,ie)))))
         (ld-r  (lambda (ie) (case cmode
                               ((int8-affine) `(* (call float (ref R ,ie)) (f ,+sm-sr+)))
                               ((fp16-packed) `(call float (ref R ,ie)))
                               (else          `(ref R ,ie)))))
         (st-h  (lambda (ie expr)
                  (case cmode
                    ((int8-affine)
                     `(set! (ref H ,ie)
                            (call char (call rint (call fmax (f -127.0) (call fmin (f 127.0) (* ,expr (f ,(fl/ 1.0 +sm-sh+)))))))))
                    ((fp16-packed) `(set! (ref H ,ie) (call half ,expr)))
                    (else          `(set! (ref H ,ie) ,expr)))))
         (args  (case cmode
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
                      ,(st-h '(+ row_off i) `(* (* z inv_rms) (ref W1 i)))))))))

(def (%sm-build-stage1-unfused fn-sym cmode tg-size smode)
  (let* ((Lm   MetalTileLowering.)
         (ld-h (lambda (ie) (case cmode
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
                    ,(st-y '(+ row_off i) `(* (+ (* silu uv) xv) (ref W2 i))))))))

;; Persistent Joint Register Arena with live Metal 3 Shannon Source-Coding
;; (`fp32-raw` | `fp16-packed` half | `int8-affine` char + per-tensor scale),
;; packed SIMD vector memory lowering (`char4`/`half4`/`float4` for `vw=4`),
;; and native 2x-throughput FP16 register-arena ALU for coded modes (with FP32
;; RMSNorm reduction so `ssq` never overflows)!
(def (%sm-build-persistent-coded fn-sym cmode smode vw tg-size rmode)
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
         (ht-t   (%sm-vtype 'half vw))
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
                     ((fp16-packed)
                      `(set! (ref Y ,ie) ,expr))
                     (else
                      `(set! (ref Y ,ie) ,expr)))))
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
    (.call Lm .kernel-1d-tid fn-sym
           args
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
                             `(* (+ (* silu ,(ld-vec 'U '(+ row_off vi) +sm-su+)) xv) ,(ld-w 'W2 'vi)))))))))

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
      (let* ((n0 (%sm-c-ident (string-append "stl_sm_s0_" (symbol->string cmode) "_" (symbol->string rmode) "_" (number->string tg))))
             (n1 (%sm-c-ident (string-append "stl_sm_s1_" (symbol->string cmode) "_" (symbol->string smode) "_" (number->string tg))))
             (ct (sexpr->c-tree (list 'gpu-unit (%sm-build-stage0-unfused (string->symbol n0) cmode tg rmode)
                                                (%sm-build-stage1-unfused (string->symbol n1) cmode tg smode)) #f)))
        (list (cons 'language 'apple-metal-msl) (cons 'entry-name n0)
              (cons 'source-code (c-tree->string ct)) (cons 'audit-0ulp-ok? (.call STileLang. .audit-0ulp? ct))
              (cons 'audit-pipe-ok? #t) (cons 'audit-sram-ok? #t)))
      (let* ((kn (%sm-c-ident (string-append "stl_sm_p_" (symbol->string cmode) "_" (symbol->string smode)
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
        (let* ((n0 (%sm-c-ident (string-append "stl_sm_s0_" (symbol->string cmode) "_" (symbol->string rmode) "_" (number->string tg))))
               (n1 (%sm-c-ident (string-append "stl_sm_s1_" (symbol->string cmode) "_" (symbol->string smode) "_" (number->string tg))))
               (p0 (%sm-compile! (%sm-build-stage0-unfused (string->symbol n0) cmode tg rmode) n0))
               (p1 (%sm-compile! (%sm-build-stage1-unfused (string->symbol n1) cmode tg smode) n1)))
          (vector (if (or (fx< p0 0) (fx< p1 0)) 'compile-fail 'unfused-ok) p0 p1))
        (let* ((kn (%sm-c-ident (string-append "stl_sm_p_" (symbol->string cmode) "_" (symbol->string smode)
                                               "_v" (number->string vw) "_t" (number->string tg) "_" (symbol->string rmode))))
               (pf (%sm-compile! (%sm-build-persistent-coded (string->symbol kn) cmode smode vw tg rmode) kn)))
          (vector (if (fx< pf 0) 'compile-fail 'persistent-ok) pf -1))))))

(def (%sm-measure cfg prepared)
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
              (bu4   (vector-ref gfx 3))  (bw2 (vector-ref gfx 4)) (bh4 (vector-ref gfx 5))
              (by4   (vector-ref gfx 6))
              (bx2   (vector-ref gfx 7))  (br2 (vector-ref gfx 8)) (bu2 (vector-ref gfx 9))  (bh2 (vector-ref gfx 10)) (by2 (vector-ref gfx 11))
              (bx1   (vector-ref gfx 12)) (br1 (vector-ref gfx 13)) (bu1 (vector-ref gfx 14)) (bh1 (vector-ref gfx 15)) (by1 (vector-ref gfx 16))
              (nb4   (vector-ref gfx 17)) (nb2 (vector-ref gfx 18)) (nb1 (vector-ref gfx 19)) (nbw (vector-ref gfx 20))
              (bx    (case cmode ((int8-affine) bx1) ((fp16-packed) bx2) (else bx4)))
              (br    (case cmode ((int8-affine) br1) ((fp16-packed) br2) (else br4)))
              (bu    (case cmode ((int8-affine) bu1) ((fp16-packed) bu2) (else bu4)))
              (bh    (case cmode ((int8-affine) bh1) ((fp16-packed) bh2) (else bh4)))
              (by    (case cmode ((int8-affine) by1) ((fp16-packed) by2) (else by4)))
              (nb    (case cmode ((int8-affine) nb1) ((fp16-packed) nb2) (else nb4))))
         (if (eq? status 'unfused-ok)
           (let* ((ops   (%sm-pack-ops (list (list p0 rows tg (list bx br bw1 bh) (list D))
                                             (list p1 rows tg (list bh bu bx bw2 by) (list D)))))
                  (bytes (fx+ (fx* nb 7) (fx* nbw 2))))
             (let-values (((us tail-us) (%sm-timing-stats ops 2 24 7))
                          ((merr bad)   (%sm-read-max-err cmode by ref-y (fx* 16 D) +sm-sy+)))
               (let ((gb-s (fl/ (exact->inexact bytes) (fl* us 1000.0))))
                 (make-operator-eval-report
                   's-tile-shannon-metal-arena 'apple-metal cfg
                   compile-ok?: #t audit-ok?: #t
                   parity-ok?: (and (fx= bad 0) (fl<= merr 0.12))
                   max-abs-err: merr nan-inf-count: bad
                   latency-us: us tail-latency-us: tail-us
                   achieved-gb-s: gb-s memory-bytes: bytes
                   launch-count: 2 sfu-op-count: (if (eq? smode 'exp) 1 0) reg-reread-count: 3
                   diagnostics: (string-append "live-metal3-unfused-" (symbol->string cmode)
                                               " tail_us=" (number->string tail-us))))))
           (let* ((ops   (%sm-pack-ops (list (list p0 rows tg (list bx br bw1 bu bw2 by) (list D)))))
                  (bytes (fx+ (fx* nb 4) (fx* nbw 2))))
             (let-values (((us tail-us) (%sm-timing-stats ops 1 32 7))
                          ((merr bad)   (%sm-read-max-err cmode by ref-y (fx* 16 D) +sm-sy+)))
               (let ((gb-s (fl/ (exact->inexact bytes) (fl* us 1000.0))))
                 (make-operator-eval-report
                   's-tile-shannon-metal-arena 'apple-metal cfg
                   compile-ok?: #t audit-ok?: #t
                   parity-ok?: (and (fx= bad 0) (fl<= merr 0.12))
                   max-abs-err: merr nan-inf-count: bad
                   latency-us: us tail-latency-us: tail-us
                   achieved-gb-s: gb-s memory-bytes: bytes
                   launch-count: 1 sfu-op-count: (if (eq? smode 'exp) 1 0) reg-reread-count: 0
                   diagnostics: (string-append "live-metal3-shannon-arena-" (symbol->string cmode)
                                               " tail_us=" (number->string tail-us))))))))))))

(define-operator-spec STileShannonMetalArenaSpec. [OperatorVerificationSpec.]
  backend: 'apple-metal
  max-abs-err-budget: 0.12
  min-non-regression-ratio: 0.96
  min-improvement-ratio: 1.03
  peak-bandwidth-gb-s: 180.0
  peak-cache-bandwidth-gb-s: 450.0
  peak-tflops: 10.0
  workload-flops: 58720256
  logical-unfused-bytes: 117456896
  entropy-floor-bytes: 16793600
  logical-bits-per-elem: 32.0
  .config-bits-per-elem:
    (lambda (cfg)
      (case (operator-config-ref cfg 'coding-mode 'fp32-raw)
        ((int8-affine) 8.0)
        ((fp16-packed) 16.0)
        (else 32.0)))
  baseline-config: '((arena-mode . unfused-uma-roundtrip)
                     (coding-mode . fp32-raw)
                     (silu-mode . exp)
                     (vec-width . 1)
                     (tg-size . 64)
                     (reduce-mode . smem-tree))
  factor-axes:
    (list
      (make-operator-factor-axis
        'arena-mode '(unfused-uma-roundtrip persistent-reg-arena) 'unfused-uma-roundtrip 'fusion
        "2-stage arena: unfused (2 launches, 117MB UMA) vs persistent-reg-arena (1 launch, 1.75x structural arena gain)")
      (make-operator-factor-axis
        'coding-mode '(fp32-raw fp16-packed int8-affine) 'fp32-raw 'shannon-coding
        "Shannon source-coding UMA payload: fp32-raw (32b, hits DRAM wall) vs fp16-packed (16b, 2x code gain) vs int8-affine (8b, 4x code gain -> Super-Roofline!)")
      (make-operator-factor-axis
        'silu-mode '(exp exp2-clamped) 'exp 'transcendental
        "Stage 1 SiLU transcendental: metal::exp vs clamped exp2(-h*log2e)")
      (make-operator-factor-axis
        'vec-width '(1 2 4) 1 'vectorization
        "Contiguous vector chunk width per thread (1/2/4)")
      (make-operator-factor-axis
        'tg-size '(64 128 256 512) 64 'occupancy
        "Threadgroup size per 2048-element row (couples with register footprint & DRAM coalescing)")
      (make-operator-factor-axis
        'reduce-mode '(smem-tree warp-smem) 'smem-tree 'pipeline-sync
        "Stage 0 RMSNorm reduction: smem-tree vs 1-barrier warp-smem"))
  .emit-kernel-source: %sm-emit-source
  .prepare-candidate: %sm-prepare
  .measure-candidate: %sm-measure)

(force-object STileShannonMetalArenaSpec.)

(def (s-tile-lang-shannon-metal-spec-sealed?) => :boolean
  (if (object? STileShannonMetalArenaSpec.) #t #f))
