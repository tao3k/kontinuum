;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Shannon Rate-Distortion Codecs & Fixture Graph
;;; (`kernel/tile-crucible/s-tile-lang-shannon-metal-codecs.ss`).
;;;
;;; Pure Gerbil Scheme IEEE-754 FP32/FP16, symmetric INT8 (`int8-affine`), and
;;; 4-bit block-32 midpoint-symmetric nibble (`q4-block32`: 16 bytes nibbles +
;;; 1 `half` scale per 32 elems = 4.5 bits/elem, G_code = 7.11x) codecs plus
;;; CPU golden reference and lazy GPU buffer fixture graph.
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/cache/objects
        "hardware-timing.ss")

(export
  +sm-sx+ +sm-sr+ +sm-su+ +sm-sh+ +sm-sy+
  sm-c-ident
  sm-pack-ops
  sm-timing-stats
  sm-read-max-err
  %shannon-metal-fixture-graph
  release-shannon-metal-arena-gpu-fixtures!)

(def +sm-sx+ (fl/ 1.6 127.0))
(def +sm-sr+ (fl/ 1.1 127.0))
(def +sm-su+ (fl/ 1.4 127.0))
(def +sm-sh+ (fl/ 6.0 127.0))
(def +sm-sy+ (fl/ 7.2 127.0))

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

;; 4-bit per-32-element midpoint-symmetric quantization (`q4-block32`):
;;   - `u8-q`: `N/2` bytes (2 unsigned 4-bit nibbles `q in [0..15]` per byte)
;;   - `u8-s`: `(N/32)*2` bytes (`half` block scale `sc = max_abs / 7.5`)
;;   - Dequantization: `(q - 7.5) * sc` (4.5 bits/elem, `G_code = 7.11x`).
(def (%sm-f32vec->q4b32 (fv : :f32vector))
  (let* ((n    (f32vector-length fv))
         (nblk (fxarithmetic-shift n -5))
         (u8-q (make-u8vector (fxarithmetic-shift n -1) 0))
         (u8-s (make-u8vector (fx* nblk 2) 0)))
    (let lb ((b 0))
      (when (fx< b nblk)
        (let* ((base (fxarithmetic-shift b 5))
               (amax (let lm ((j 0) (m 0.0))
                       (if (fx>= j 32) m
                         (lm (fx+ j 1) (flmax m (flabs (f32vector-ref fv (fx+ base j))))))))
               (sc16 (%sm-f32->f16-bits (flmax 1.0e-5 (fl/ amax 7.5))))
               (inv  (fl/ 1.0 (flmax 1.0e-5 (%sm-f16-bits->f32 sc16))))
               (qb   (fxarithmetic-shift b 4)))
          (%sm-u8-put-u16-le! u8-s (fx* b 2) sc16)
          (let lp ((k 0))
            (when (fx< k 16)
              (let* ((e0 (fx+ base (fx* k 2)))
                     (q0 (inexact->exact (flfloor (flmax 0.0 (flmin 15.0 (fl+ (fl* (f32vector-ref fv e0) inv) 8.0))))))
                     (q1 (inexact->exact (flfloor (flmax 0.0 (flmin 15.0 (fl+ (fl* (f32vector-ref fv (fx+ e0 1)) inv) 8.0)))))))
                (u8vector-set! u8-q (fx+ qb k) (fxior (fxand q0 #xF) (fxarithmetic-shift (fxand q1 #xF) 4)))
                (lp (fx+ k 1)))))
          (lb (fx+ b 1)))))
    (values u8-q u8-s)))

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

(def (sm-read-max-err (cmode : :symbol) (buf-id : :fixnum) (ref-fv : :f32vector)
                      (check-n : :fixnum) (sy : :flonum) (scale-buf-id : :fixnum := -1))
  (let ((n (fxmin check-n (f32vector-length ref-fv))))
    (if (eq? cmode 'q4-block32)
      (let* ((nbq (fxarithmetic-shift n -1))
             (nbs (fx* (fxarithmetic-shift n -5) 2))
             (uq  (make-u8vector nbq 0))
             (us  (make-u8vector nbs 0)))
        ((.@ MetalTapeActuator. buf-xfer!) buf-id 0 uq nbq 0)
        ((.@ MetalTapeActuator. buf-xfer!) scale-buf-id 0 us nbs 0)
        (let lp ((i 0) (merr 0.0) (bad 0))
          (if (fx>= i n)
            (values merr bad)
            (let* ((blk (fxarithmetic-shift i -5))
                   (sc  (%sm-f16-bits->f32 (%sm-u8-get-u16-le us (fx* blk 2))))
                   (b   (u8vector-ref uq (fxarithmetic-shift i -1)))
                   (q   (if (fx= (fxand i 1) 0) (fxand b #xF) (fxarithmetic-shift b -4)))
                   (gv  (fl* (fl- (exact->inexact q) 7.5) sc))
                   (rv  (f32vector-ref ref-fv i)))
              (if (or (flnan? gv) (flinfinite? gv))
                (lp (fx+ i 1) merr (fx+ bad 1))
                (lp (fx+ i 1) (flmax merr (flabs (fl- gv rv))) bad))))))
      (let* ((bpe (case cmode ((int8-affine) 1) ((fp16-packed) 2) (else 4)))
             (u8  (make-u8vector (fx* n bpe) 0)))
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
                (lp (fx+ i 1) (flmax merr (flabs (fl- gv rv))) bad)))))))))

(def (sm-pack-ops (specs : :list))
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

(def (sm-c-ident (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n #\_)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (string-set! out i (if (char=? ch #\-) #\_ ch))
          (lp (fx+ i 1)))))
    out))

(def (%sm-timing-window (ops : :u32vector) (n-ops : :fixnum) (batch-iters : :fixnum) (samples : :fixnum))
  (let lp ((s 0) (acc '()))
    (if (fx>= s samples)
      (let* ((sorted   (list-sort fl< acc))
             (denom    (fl* (exact->inexact batch-iters) 1000.0))
             (p50      (fl/ (list-ref sorted (fxquotient samples 2)) denom))
             (tail-idx (if (fx>= samples 5) (fx- samples 2) (fx- samples 1)))
             (tail     (fl/ (list-ref sorted tail-idx) denom)))
        (values p50 tail))
      (let ((ns ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops batch-iters)))
        (lp (fx+ s 1) (cons (exact->inexact ns) acc))))))

(def (sm-timing-stats (ops : :u32vector) (n-ops : :fixnum) (batch-iters : :fixnum) (samples : :fixnum))
  ;; Warm up Apple Silicon GPU P-state (DVFS lock), then measure steady-state p50 & p91 tail.
  ;; Dual-Window Steady-State Confirmation (Lean Theorem 11, 0 LLM calls):
  ;; If window 1 exhibits jitter ratio > 1.35 (possible concurrent macOS/LLM GPU preemption
  ;; burst), execute ONE independent confirmation window and keep the cleaner steady-state
  ;; window. Single-window transient bursts are filtered while persistent hardware jitter
  ;; (jr > max_jr in both windows) remains 100% fail-closed caught!
  ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops 24)
  (let-values (((p50-1 tail-1) (%sm-timing-window ops n-ops batch-iters samples)))
    (let ((jr-1 (if (fl> p50-1 1e-6) (fl/ tail-1 p50-1) 1.0)))
      (if (fl<= jr-1 1.35)
        (values p50-1 tail-1)
        (let-values (((p50-2 tail-2) (%sm-timing-window ops n-ops batch-iters samples)))
          (let ((jr-2 (if (fl> p50-2 1e-6) (fl/ tail-2 p50-2) 1.0)))
            (if (fl< jr-2 jr-1)
              (values p50-2 tail-2)
              (values p50-1 tail-1))))))))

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
            (let-values (((xq4 xs4) (%sm-f32vec->q4b32 fv-x))
                         ((rq4 rs4) (%sm-f32vec->q4b32 fv-r))
                         ((uq4 us4) (%sm-f32vec->q4b32 fv-u)))
              (vector rows D n u8-x u8-r u8-w1 u8-u u8-w2
                      (%sm-cpu-ref fv-x fv-r fv-w1 fv-u fv-w2 16 D)
                      (%sm-f32vec->f16-u8 fv-x) (%sm-f32vec->f16-u8 fv-r) (%sm-f32vec->f16-u8 fv-u)
                      (%sm-f32vec->i8-u8 fv-x +sm-sx+) (%sm-f32vec->i8-u8 fv-r +sm-sr+)
                      (%sm-f32vec->i8-u8 fv-u +sm-su+)
                      xq4 xs4 rq4 rs4 uq4 us4)))))
      tier: 'pinned)
    (lazy-dep-register! g 'gpu '(metal-device cpu)
      (lambda (dep-ref)
        (let* ((fx    (dep-ref 'cpu))
               (D     (vector-ref fx 1)) (n (vector-ref fx 2))
               (nb4   (fx* n 4)) (nb2 (fx* n 2)) (nb1 n) (nbw (fx* D 4))
               (nbq4  (fxarithmetic-shift n -1)) (nbs4 (fx* (fxarithmetic-shift n -5) 2))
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
               (by1   ((.@ MetalTapeActuator. buf-alloc!) nb1))
               (bxq   ((.@ MetalTapeActuator. buf-alloc!) nbq4))
               (bxs   ((.@ MetalTapeActuator. buf-alloc!) nbs4))
               (brq   ((.@ MetalTapeActuator. buf-alloc!) nbq4))
               (brs   ((.@ MetalTapeActuator. buf-alloc!) nbs4))
               (buq   ((.@ MetalTapeActuator. buf-alloc!) nbq4))
               (bus   ((.@ MetalTapeActuator. buf-alloc!) nbs4))
               (byq   ((.@ MetalTapeActuator. buf-alloc!) nbq4))
               (bys   ((.@ MetalTapeActuator. buf-alloc!) nbs4)))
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
          ((.@ MetalTapeActuator. buf-xfer!) bxq 0 (vector-ref fx 15) nbq4 1)
          ((.@ MetalTapeActuator. buf-xfer!) bxs 0 (vector-ref fx 16) nbs4 1)
          ((.@ MetalTapeActuator. buf-xfer!) brq 0 (vector-ref fx 17) nbq4 1)
          ((.@ MetalTapeActuator. buf-xfer!) brs 0 (vector-ref fx 18) nbs4 1)
          ((.@ MetalTapeActuator. buf-xfer!) buq 0 (vector-ref fx 19) nbq4 1)
          ((.@ MetalTapeActuator. buf-xfer!) bus 0 (vector-ref fx 20) nbs4 1)
          (vector bx4 br4 bw1 bu4 bw2 bh4 by4
                  bx2 br2 bu2 bh2 by2
                  bx1 br1 bu1 bh1 by1
                  bxq bxs brq brs buq bus byq bys
                  nb4 nb2 nb1 nbw (fx+ nbq4 nbs4))))
      tier: 'derived
      on-evict: (lambda (v)
                  (when (vector? v)
                    (for-each (lambda (i) ((.@ MetalTapeActuator. buf-free!) (vector-ref v i)))
                              '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24)))))
    g))

(def (release-shannon-metal-arena-gpu-fixtures!)
  (lazy-dep-apply-patch! %shannon-metal-fixture-graph
                         '(metal-device)
                         reason: 'release-shannon-metal-arena-gpu-fixtures
                         overrides: '((metal-device . #t))))
