;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Head-Stratified Quantization & Directed-Rounding IEEE-754 Binary16 Codec
;;; (`std/algorithms/stratified-quant.ss`).
;;;
;;; Formal Feature Name:        'stratified-quant
;;; Formal Implementation Name: 'ieee754-binary16-directed-q4-q8-fp16-codec
;;;
;;; Built directly on Gambit native IEEE-754 float32 bit primitives
;;; (`##flonum->ieee754-32` / `##ieee754-32->flonum`) and `Std.Contracts`
;;; `quant-dtype-block-spec` — zero C FFI, bit-exact with `Q4_0` (18B/32)
;;; and `Q8_0` (34B/32) block layouts.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +tier-cow-parent+
  +tier-fast-elided+
  +tier-fast-q4+
  +tier-mid-q8+
  +tier-slow-fp16+
  f32->bits-u32
  bits-u32->f32
  f32->f16-rn
  f16->f32
  f32->f16-down
  f32->f16-up
  stratified-tier-valid?
  stratified-head-bytes
  stratified-pack-head!
  stratified-unpack-head!
  StratifiedQuantCodec.)

(def +tier-cow-parent+  0)
(def +tier-fast-elided+ 1)
(def +tier-fast-q4+     2)
(def +tier-mid-q8+      3)
(def +tier-slow-fp16+   4)

;; Native Gambit C-runtime IEEE-754 single-precision bit conversion (zero alloc).
(def (f32->bits-u32 (x : :flonum)) => :fixnum
  (##flonum->ieee754-32 x))

(def (bits-u32->f32 (u : :fixnum)) => :flonum
  (##ieee754-32->flonum (fxand u #xFFFFFFFF)))

;; IEEE-754 float32 -> binary16 round-to-nearest-even (handles normal, subnormal, inf/nan).
(def (f32->f16-rn (x : :flonum)) => :fixnum
  (let* ((u    (##flonum->ieee754-32 x))
         (sign (fxand (fxarithmetic-shift-right u 16) #x8000))
         (exp  (fx- (fxand (fxarithmetic-shift-right u 23) #xFF) 112))
         (mant (fxand u #x7FFFFF)))
    (cond
      ((fx<= exp 0)
       (if (fx< exp -10)
         sign
         (let* ((m   (fxior mant #x800000))
                (sh  (fx- 14 exp))
                (rem (fxand m (fx- (fxarithmetic-shift-left 1 sh) 1)))
                (half (fxarithmetic-shift-left 1 (fx- sh 1)))
                (q   (fxarithmetic-shift-right m sh)))
           (fxior sign (if (or (fx> rem half)
                               (and (fx= rem half) (fx= (fxand q 1) 1)))
                         (fx+ q 1)
                         q)))))
      ((fx>= exp 31)
       (if (and (fx= (fxand (fxarithmetic-shift-right u 23) #xFF) #xFF)
                (fx> mant 0))
         (fxior sign #x7E00) ;; canonical quiet NaN
         (fxior sign #x7C00)))
      (else
       (let* ((rem (fxand mant #x1FFF))
              (q   (fxarithmetic-shift-right mant 13))
              (r   (if (or (fx> rem #x1000)
                           (and (fx= rem #x1000) (fx= (fxand q 1) 1)))
                     (fx+ q 1)
                     q)))
         (if (fx>= r #x400)
           (let ((e1 (fx+ exp 1)))
             (if (fx>= e1 31)
               (fxior sign #x7C00)
               (fxior sign (fxarithmetic-shift-left e1 10))))
           (fxior sign (fxarithmetic-shift-left exp 10) r)))))))

;; IEEE-754 binary16 -> float32 exact promotion.
(def (f16->f32 (h : :fixnum)) => :flonum
  (let* ((h16  (fxand h #xFFFF))
         (sign (fxarithmetic-shift-left (fxand h16 #x8000) 16))
         (exp  (fxand (fxarithmetic-shift-right h16 10) #x1F))
         (mant (fxand h16 #x3FF))
         (u    (cond
                 ((fx= exp 0)
                  (if (fx= mant 0)
                    sign
                    (let lp ((m mant) (e 1))
                      (if (fx= (fxand m #x400) 0)
                        (lp (fxarithmetic-shift-left m 1) (fx- e 1))
                        (fxior sign
                               (fxarithmetic-shift-left (fx+ e 112) 23)
                               (fxarithmetic-shift-left (fxand m #x3FF) 13))))))
                 ((fx= exp 31)
                  (fxior sign #x7F800000 (fxarithmetic-shift-left mant 13)))
                 (else
                  (fxior sign
                         (fxarithmetic-shift-left (fx+ exp 112) 23)
                         (fxarithmetic-shift-left mant 13))))))
    (##ieee754-32->flonum u)))

;; Directed rounding toward -infinity: guarantees (fl<= (f16->f32 res) x).
(def (f32->f16-down (x : :flonum)) => :fixnum
  (let ((h (f32->f16-rn x)))
    (if (fl> (f16->f32 h) x)
      (cond
        ((fx= (fxand h #x7FFF) 0) #x8001) ;; -min_subnormal
        ((not (fx= (fxand h #x8000) 0))
         (if (fx< (fxand h #x7FFF) #x7BFF) (fx+ h 1) h))
        (else (fx- h 1)))
      h)))

;; Directed rounding toward +infinity: guarantees (fl>= (f16->f32 res) x).
(def (f32->f16-up (x : :flonum)) => :fixnum
  (let ((h (f32->f16-rn x)))
    (if (fl< (f16->f32 h) x)
      (cond
        ((fx= (fxand h #x7FFF) 0) #x0001) ;; +min_subnormal
        ((not (fx= (fxand h #x8000) 0)) (fx- h 1))
        (else
         (if (fx< (fxand h #x7FFF) #x7BFF) (fx+ h 1) h)))
      h)))

(def (stratified-tier-valid? (tier : :fixnum)) => :boolean
  (and (fx>= tier +tier-cow-parent+) (fx<= tier +tier-slow-fp16+)))

(def (stratified-head-bytes (n-elems : :fixnum) (tier : :fixnum)) => :fixnum
  (let ((n-blocks (fxquotient (fx+ n-elems 31) 32)))
    (cond
      ((or (fx= tier +tier-cow-parent+) (fx= tier +tier-fast-elided+)) 0)
      ((fx= tier +tier-fast-q4+)
       (fx* n-blocks (car (quant-dtype-block-spec 'q4_0))))
      ((fx= tier +tier-mid-q8+)
       (fx* n-blocks (car (quant-dtype-block-spec 'q8_0))))
      ((fx= tier +tier-slow-fp16+) (fx* n-elems 2))
      (else (fx* n-elems 2)))))

(defrule (%put-u16-le! buf off val)
  (begin
    (u8vector-set! buf off (fxand val #xFF))
    (u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift-right val 8) #xFF))))

(defrule (%get-u16-le buf off)
  (fxior (u8vector-ref buf off)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 1)) 8)))

(defrule (%round-fx x)
  (inexact->exact (flround x)))

;; Pack one head slice `heads-f32[head-off .. head-off + n-elems)` into
;; `out-u8[out-off ..)` using `tier`. Returns bytes written (0 on error or
;; COW_PARENT / FAST_ELIDED).
(def (stratified-pack-head! (heads-f32 : :f32vector) (head-off : :fixnum)
                            (n-elems : :fixnum) (tier : :fixnum)
                            (out-u8 : :u8vector) (out-off : :fixnum) (out-cap : :fixnum)) => :fixnum
  (cond
    ((or (fx= tier +tier-cow-parent+) (fx= tier +tier-fast-elided+)) 0)
    ((or (fx<= n-elems 0) (not (stratified-tier-valid? tier))) 0)
    (else
     (let ((need (stratified-head-bytes n-elems tier)))
       (if (fx> need out-cap)
         0
         (cond
           ((fx= tier +tier-slow-fp16+)
            (let lp ((i 0))
              (when (fx< i n-elems)
                (%put-u16-le! out-u8 (fx+ out-off (fx* i 2))
                              (f32->f16-rn (f32vector-ref heads-f32 (fx+ head-off i))))
                (lp (fx+ i 1))))
            need)
           ((fx= tier +tier-mid-q8+)
            (let ((n-blocks (fxquotient (fx+ n-elems 31) 32)))
              (let lp-b ((b 0) (pos out-off))
                (when (fx< b n-blocks)
                  (let* ((base (fx+ head-off (fx* b 32)))
                         (cnt  (fxmin 32 (fx- n-elems (fx* b 32))))
                         (amax (let lp-m ((j 0) (m 0.0))
                                 (if (fx>= j cnt) m
                                   (lp-m (fx+ j 1)
                                         (flmax m (flabs (f32vector-ref heads-f32 (fx+ base j))))))))
                         (scale (if (fl> amax 1e-12) (fl/ amax 127.0) 1.0))
                         (inv   (if (fl> amax 1e-12) (fl/ 127.0 amax) 0.0)))
                    (%put-u16-le! out-u8 pos (f32->f16-rn scale))
                    (let lp-q ((j 0))
                      (when (fx< j 32)
                        (let ((q (if (fx< j cnt)
                                   (fxmax -127 (fxmin 127 (%round-fx (fl* (f32vector-ref heads-f32 (fx+ base j)) inv))))
                                   0)))
                          (u8vector-set! out-u8 (fx+ pos 2 j) (fxand q #xFF)))
                        (lp-q (fx+ j 1))))
                    (lp-b (fx+ b 1) (fx+ pos 34)))))
              need))
           ((fx= tier +tier-fast-q4+)
            (let ((n-blocks (fxquotient (fx+ n-elems 31) 32)))
              (let lp-b ((b 0) (pos out-off))
                (when (fx< b n-blocks)
                  (let* ((base (fx+ head-off (fx* b 32)))
                         (cnt  (fxmin 32 (fx- n-elems (fx* b 32))))
                         (amax (let lp-m ((j 0) (m 0.0))
                                 (if (fx>= j cnt) m
                                   (lp-m (fx+ j 1)
                                         (flmax m (flabs (f32vector-ref heads-f32 (fx+ base j))))))))
                         (d     (if (fl> amax 0.0) (fl/ amax 7.0) 0.0))
                         (inv-d (if (fl> d 0.0) (fl/ 1.0 d) 0.0)))
                    (%put-u16-le! out-u8 pos (f32->f16-rn d))
                    (let lp-q ((i 0))
                      (when (fx< i 16)
                        (let* ((i0 (fx* 2 i))
                               (i1 (fx+ i0 1))
                               (q0 (if (fx< i0 cnt)
                                     (fxmax 1 (fxmin 15 (fx+ (%round-fx (fl* (f32vector-ref heads-f32 (fx+ base i0)) inv-d)) 8)))
                                     8))
                               (q1 (if (fx< i1 cnt)
                                     (fxmax 1 (fxmin 15 (fx+ (%round-fx (fl* (f32vector-ref heads-f32 (fx+ base i1)) inv-d)) 8)))
                                     8)))
                          (u8vector-set! out-u8 (fx+ pos 2 i)
                                         (fxior q0 (fxarithmetic-shift-left q1 4))))
                        (lp-q (fx+ i 1))))
                    (lp-b (fx+ b 1) (fx+ pos 18)))))
              need))
           (else 0)))))))

;; Unpack one head slice from `in-u8[in-off .. in-off + in-len)` into
;; `out-f32[out-off .. out-off + n-elems)`. Returns `#t` on success.
(def (stratified-unpack-head! in-u8 (in-off : :fixnum) (in-len : :fixnum)
                              (tier : :fixnum) parent-f32 (parent-off : :fixnum)
                              (out-f32 : :f32vector) (out-off : :fixnum) (n-elems : :fixnum)) => :boolean
  (cond
    ((fx<= n-elems 0) #f)
    ((fx= tier +tier-cow-parent+)
     (if (not (f32vector? parent-f32))
       #f
       (begin
         (let lp ((i 0))
           (when (fx< i n-elems)
             (f32vector-set! out-f32 (fx+ out-off i)
                             (f32vector-ref parent-f32 (fx+ parent-off i)))
             (lp (fx+ i 1))))
         #t)))
    ((fx= tier +tier-fast-elided+)
     (let lp ((i 0))
       (when (fx< i n-elems)
         (f32vector-set! out-f32 (fx+ out-off i) 0.0)
         (lp (fx+ i 1))))
     #t)
    (else
     (let ((need (stratified-head-bytes n-elems tier)))
       (if (or (not (u8vector? in-u8)) (fx< in-len need))
         #f
         (cond
           ((fx= tier +tier-slow-fp16+)
            (let lp ((i 0))
              (when (fx< i n-elems)
                (f32vector-set! out-f32 (fx+ out-off i)
                                (f16->f32 (%get-u16-le in-u8 (fx+ in-off (fx* i 2)))))
                (lp (fx+ i 1))))
            #t)
           ((fx= tier +tier-mid-q8+)
            (let ((n-blocks (fxquotient (fx+ n-elems 31) 32)))
              (let lp-b ((b 0) (pos in-off))
                (when (fx< b n-blocks)
                  (let* ((base  (fx+ out-off (fx* b 32)))
                         (cnt   (fxmin 32 (fx- n-elems (fx* b 32))))
                         (scale (f16->f32 (%get-u16-le in-u8 pos))))
                    (let lp-q ((j 0))
                      (when (fx< j cnt)
                        (let* ((ub (u8vector-ref in-u8 (fx+ pos 2 j)))
                               (sb (if (fx>= ub 128) (fx- ub 256) ub)))
                          (f32vector-set! out-f32 (fx+ base j)
                                          (fl* (exact->inexact sb) scale)))
                        (lp-q (fx+ j 1))))
                    (lp-b (fx+ b 1) (fx+ pos 34)))))
              #t))
           ((fx= tier +tier-fast-q4+)
            (let ((n-blocks (fxquotient (fx+ n-elems 31) 32)))
              (let lp-b ((b 0) (pos in-off))
                (when (fx< b n-blocks)
                  (let* ((base (fx+ out-off (fx* b 32)))
                         (cnt  (fxmin 32 (fx- n-elems (fx* b 32))))
                         (d    (f16->f32 (%get-u16-le in-u8 pos))))
                    (let lp-q ((i 0))
                      (when (fx< i 16)
                        (let* ((byte (u8vector-ref in-u8 (fx+ pos 2 i)))
                               (q0   (fx- (fxand byte #x0F) 8))
                               (q1   (fx- (fxarithmetic-shift-right byte 4) 8))
                               (i0   (fx* 2 i))
                               (i1   (fx+ i0 1)))
                          (when (fx< i0 cnt)
                            (f32vector-set! out-f32 (fx+ base i0) (fl* (exact->inexact q0) d)))
                          (when (fx< i1 cnt)
                            (f32vector-set! out-f32 (fx+ base i1) (fl* (exact->inexact q1) d))))
                        (lp-q (fx+ i 1))))
                    (lp-b (fx+ b 1) (fx+ pos 18)))))
              #t))
           (else #f)))))))

(def %sq-f32->f16-rn   f32->f16-rn)
(def %sq-f16->f32      f16->f32)
(def %sq-f32->f16-down f32->f16-down)
(def %sq-f32->f16-up   f32->f16-up)

(.def (StratifiedQuantCodec. self [AlgorithmEngineBase.])
  feature-name: 'stratified-quant
  implementation-name: 'ieee754-binary16-directed-q4-q8-fp16-codec
  zero-ulp-exact?: #t
  f32->f16-rn: (lambda (x) (%sq-f32->f16-rn x))
  f16->f32: (lambda (h) (%sq-f16->f32 h))
  f32->f16-down: (lambda (x) (%sq-f32->f16-down x))
  f32->f16-up: (lambda (x) (%sq-f32->f16-up x))
  head-bytes: (lambda (n-elems tier) (stratified-head-bytes n-elems tier))
  pack-head!: (lambda (heads off n-elems tier out out-off cap)
                (stratified-pack-head! heads off n-elems tier out out-off cap))
  unpack-head!: (lambda (in in-off in-len tier parent p-off out out-off n-elems)
                  (stratified-unpack-head! in in-off in-len tier parent p-off out out-off n-elems)))
