;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme IEEE-754 Binary Codec & Host N-Gram PLE Gatherer
;;; (`runtime/wavefront/ple-host-gather.ss`).
;;;
;;; Replaces C `kont_mg_ple_gather_host` (`metal_graph_store.m`): reads cold
;;; host-only PLE lookup rows directly from the zero-copy mmap GGUF store via
;;; `c-kont-gguf-store-read-bytes` and decodes `IQ4_NL` / `BF16` / `F16` rows
;;; bit-exact to 0-ULP in pure Gerbil Scheme.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u16-le u8-ref-u32-le u8-ref-f32-le)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store)

(export
  f32->u32-bits
  f16-u16->f32
  bf16-u16->f32
  (struct-out ple-host-state)
  make-ple-host-binding
  ple-gather-slot!)

;; Exact IEEE-754 float32 bit encoding in pure Scheme (0-ULP round-to-nearest-even).
(def (f32->u32-bits x)
  (let ((v (exact->inexact x)))
    (cond
      ((fl= v 0.0) (if (fl< (fl/ 1.0 v) 0.0) #x80000000 0))
      ((not (flfinite? v))
       (cond ((flnan? v) #x7FC00000)
             ((fl< v 0.0) #xFF800000)
             (else #x7F800000)))
      (else
       (let* ((sign (if (fl< v 0.0) #x80000000 0))
              (a    (flabs v))
              (e0   (inexact->exact (flfloor (fl/ (fllog a) (fllog 2.0))))))
         (let adj ((e e0))
           (let ((p (flexpt 2.0 (exact->inexact e))))
             (cond
               ((fl>= a (fl* 2.0 p)) (adj (+ e 1)))
               ((fl< a p)            (adj (- e 1)))
               ((< (+ e 127) 1)
                (let ((mant (inexact->exact (flround (fl* a (flexpt 2.0 149.0))))))
                  (bitwise-ior sign (min #x007FFFFF (max 0 mant)))))
               ((>= (+ e 127) 255)
                (bitwise-ior sign #x7F800000))
               (else
                (let* ((frac (fl- (fl/ a p) 1.0))
                       (mant (inexact->exact (flround (fl* frac 8388608.0)))))
                  (if (>= mant 8388608)
                    (let ((e2 (+ e 128)))
                      (if (>= e2 255) (bitwise-ior sign #x7F800000)
                        (bitwise-ior sign (arithmetic-shift e2 23))))
                    (bitwise-ior sign (arithmetic-shift (+ e 127) 23) mant))))))))))))

(def (f16-u16->f32 u16)
  (let* ((sign (if (= (bitwise-and u16 #x8000) 0) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift u16 -10) #x1F))
         (mant (bitwise-and u16 #x3FF)))
    (cond
      ((= exp 0)
       (if (= mant 0) (fl* sign 0.0)
         (fl* sign (fl* (exact->inexact mant) (flexpt 2.0 -24.0)))))
      ((= exp 31)
       (if (= mant 0) (fl* sign +inf.0) +nan.0))
      (else
       (fl* sign (fl* (fl+ 1.0 (fl/ (exact->inexact mant) 1024.0))
                      (flexpt 2.0 (exact->inexact (- exp 15)))))))))

(def (bf16-u16->f32 u16)
  (let* ((sign (if (= (bitwise-and u16 #x8000) 0) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift u16 -7) #xFF))
         (mant (bitwise-and u16 #x7F)))
    (cond
      ((= exp 0)
       (if (= mant 0) (fl* sign 0.0)
         (fl* sign (fl* (exact->inexact mant) (flexpt 2.0 -133.0)))))
      ((= exp 255) (if (= mant 0) (fl* sign +inf.0) +nan.0))
      (else
       (fl* sign (fl* (fl+ 1.0 (fl/ (exact->inexact mant) 128.0))
                      (flexpt 2.0 (exact->inexact (- exp 127)))))))))

(def +iq4-nl-lut+
  '#(-127.0 -104.0 -83.0 -65.0 -49.0 -35.0 -22.0 -10.0
        1.0   13.0  25.0  38.0  53.0  69.0  89.0 113.0))

(defstruct ple-host-state
  (tensor-name target-buf-id n-heads head-dim ggml-type vocab-rows row-bytes
   eos-id mults head-vsizes head-offsets
   x-tm1 x-tm2 saved-x-tm1 saved-x-tm2 wave-x-tm1 wave-x-tm2
   row-u8 out-f32)
  transparent: #t)

(def (make-ple-host-binding store tensor-name target-buf n-heads head-dim
                            eos-id params-u64 max-batch)
  (let ((info5 (gguf-mmap-store-tensor-info store tensor-name)))
    (if (not info5)
      #f
      (let* ((gt     (u64vector-ref info5 0))
             (ne0    (u64vector-ref info5 1))
             (vrows  (u64vector-ref info5 2))
             (rbytes (cond ((or (= gt 20) (= gt 2)) (* (arithmetic-shift ne0 -5) 18))
                           ((= gt 3)                (* (arithmetic-shift ne0 -5) 20))
                           ((= gt 6)                (* (arithmetic-shift ne0 -5) 22))
                           ((= gt 8)                (* (arithmetic-shift ne0 -5) 34))
                           ((or (= gt 30) (= gt 1)) (* ne0 2))
                           (else (* ne0 4))))
             (mults  (make-u64vector 3 0))
             (vsizes (make-u64vector n-heads 0))
             (offs   (make-u64vector n-heads 0)))
        (do ((i 0 (+ i 1))) ((= i 3))
          (u64vector-set! mults i (u64vector-ref params-u64 i)))
        (let lp ((h 0) (acc 0))
          (when (< h n-heads)
            (let ((sz (u64vector-ref params-u64 (+ 3 h))))
              (u64vector-set! vsizes h sz)
              (u64vector-set! offs h acc)
              (lp (+ h 1) (+ acc sz)))))
        (make-ple-host-state
          tensor-name target-buf n-heads head-dim gt vrows rbytes
          eos-id mults vsizes offs
          eos-id eos-id eos-id eos-id eos-id eos-id
          (make-u8vector (max 1 rbytes) 0)
          (make-f32vector (* max-batch n-heads head-dim) 0.0))))))

(def (ple-gather-slot! store ple tok out-f32 out-off)
  (let* ((H       (* (ple-host-state-n-heads ple) (ple-host-state-head-dim ple)))
         (vrows   (ple-host-state-vocab-rows ple))
         (eos     (ple-host-state-eos-id ple))
         (tname   (ple-host-state-tensor-name ple))
         (n-h     (ple-host-state-n-heads ple))
         (hd      (ple-host-state-head-dim ple))
         (rbytes  (ple-host-state-row-bytes ple))
         (gt      (ple-host-state-ggml-type ple))
         (mults   (ple-host-state-mults ple))
         (vsizes  (ple-host-state-head-vsizes ple))
         (offs    (ple-host-state-head-offsets ple))
         (row-u8  (ple-host-state-row-u8 ple))
         (mask64  #xFFFFFFFFFFFFFFFF))
    (if (= vrows 0)
      (do ((i 0 (+ i 1))) ((= i H)) (f32vector-set! out-f32 (+ out-off i) 0.0))
      (let* ((x1   (ple-host-state-x-tm1 ple))
             (x2   (ple-host-state-x-tm2 ple))
             (s0   (if (< tok 0) eos tok))
             (s1   (if (or (< x1 0) (= x1 eos)) eos x1))
             (s2   (if (or (= s1 eos) (< x2 0) (= x2 eos)) eos x2))
             (m0   (u64vector-ref mults 0))
             (m1   (u64vector-ref mults 1))
             (m2   (u64vector-ref mults 2))
             (mix2 (bitwise-xor (bitwise-and (* s0 m0) mask64)
                                (bitwise-and (* s1 m1) mask64)))
             (mix3 (bitwise-xor mix2 (bitwise-and (* s2 m2) mask64)))
             (half (arithmetic-shift n-h -1)))
        (do ((h 0 (+ h 1))) ((= h n-h))
          (let* ((m   (if (< h half) mix2 mix3))
                 (hsz (u64vector-ref vsizes h))
                 (r0  (if (> hsz 0) (+ (modulo m hsz) (u64vector-ref offs h)) 0))
                 (r   (if (>= r0 vrows) (modulo r0 vrows) r0))
                 (base (+ out-off (* h hd))))
            (gguf-mmap-store-read-bytes! store tname (* r rbytes) row-u8 rbytes)
            (cond
              ((= gt 20) ;; IQ4_NL (18B / 32 weights)
               (let ((nb (arithmetic-shift hd -5)))
                 (do ((b 0 (+ b 1))) ((= b nb))
                   (let* ((bp (* b 18))
                          (d  (f16-u16->f32 (u8-ref-u16-le row-u8 bp)))
                          (ob (+ base (* b 32))))
                     (do ((j 0 (+ j 1))) ((= j 16))
                       (let ((q (u8vector-ref row-u8 (+ bp 2 j))))
                         (f32vector-set! out-f32 (+ ob j)
                                         (fl* d (vector-ref +iq4-nl-lut+ (bitwise-and q #xF))))
                         (f32vector-set! out-f32 (+ ob j 16)
                                         (fl* d (vector-ref +iq4-nl-lut+ (arithmetic-shift q -4))))))))))
              ((= gt 3) ;; Q4_1 (20B / 32 weights: f16 d, f16 m, 16B qs)
               (let ((nb (arithmetic-shift hd -5)))
                 (do ((b 0 (+ b 1))) ((= b nb))
                   (let* ((bp (* b 20))
                          (d  (f16-u16->f32 (u8-ref-u16-le row-u8 bp)))
                          (m  (f16-u16->f32 (u8-ref-u16-le row-u8 (+ bp 2))))
                          (ob (+ base (* b 32))))
                     (do ((j 0 (+ j 1))) ((= j 16))
                       (let ((q (u8vector-ref row-u8 (+ bp 4 j))))
                         (f32vector-set! out-f32 (+ ob j)
                                         (fl+ (fl* d (exact->inexact (bitwise-and q #xF))) m))
                         (f32vector-set! out-f32 (+ ob j 16)
                                         (fl+ (fl* d (exact->inexact (arithmetic-shift q -4))) m))))))))
              ((= gt 6) ;; Q5_0 (22B / 32 weights: f16 d, u32 qh, 16B qs)
               (let ((nb (arithmetic-shift hd -5)))
                 (do ((b 0 (+ b 1))) ((= b nb))
                   (let* ((bp (* b 22))
                          (d  (f16-u16->f32 (u8-ref-u16-le row-u8 bp)))
                          (qh (u8-ref-u32-le row-u8 (+ bp 2)))
                          (ob (+ base (* b 32))))
                     (do ((j 0 (+ j 1))) ((= j 16))
                       (let* ((q   (u8vector-ref row-u8 (+ bp 6 j)))
                              (xh0 (arithmetic-shift (bitwise-and (arithmetic-shift qh (- j)) 1) 4))
                              (xh1 (arithmetic-shift (bitwise-and (arithmetic-shift qh (- (+ j 16))) 1) 4))
                              (v0  (- (bitwise-ior (bitwise-and q #xF) xh0) 16))
                              (v1  (- (bitwise-ior (arithmetic-shift q -4) xh1) 16)))
                         (f32vector-set! out-f32 (+ ob j)    (fl* d (exact->inexact v0)))
                         (f32vector-set! out-f32 (+ ob j 16) (fl* d (exact->inexact v1)))))))))
              ((= gt 2) ;; Q4_0 (18B / 32 weights: f16 d, 16B qs)
               (let ((nb (arithmetic-shift hd -5)))
                 (do ((b 0 (+ b 1))) ((= b nb))
                   (let* ((bp (* b 18))
                          (d  (f16-u16->f32 (u8-ref-u16-le row-u8 bp)))
                          (ob (+ base (* b 32))))
                     (do ((j 0 (+ j 1))) ((= j 16))
                       (let ((q (u8vector-ref row-u8 (+ bp 2 j))))
                         (f32vector-set! out-f32 (+ ob j)    (fl* d (exact->inexact (- (bitwise-and q #xF) 8))))
                         (f32vector-set! out-f32 (+ ob j 16) (fl* d (exact->inexact (- (arithmetic-shift q -4) 8))))))))))
              ((= gt 8) ;; Q8_0 (34B / 32 weights: f16 d, 32B s8)
               (let ((nb (arithmetic-shift hd -5)))
                 (do ((b 0 (+ b 1))) ((= b nb))
                   (let* ((bp (* b 34))
                          (d  (f16-u16->f32 (u8-ref-u16-le row-u8 bp)))
                          (ob (+ base (* b 32))))
                     (do ((j 0 (+ j 1))) ((= j 32))
                       (let* ((raw (u8vector-ref row-u8 (+ bp 2 j)))
                              (s8  (if (>= raw 128) (- raw 256) raw)))
                         (f32vector-set! out-f32 (+ ob j) (fl* d (exact->inexact s8)))))))))
              ((= gt 0) ;; F32
               (do ((j 0 (+ j 1))) ((= j hd))
                 (f32vector-set! out-f32 (+ base j) (u8-ref-f32-le row-u8 (* 4 j)))))
              ((= gt 30)
               (do ((j 0 (+ j 1))) ((= j hd))
                 (f32vector-set! out-f32 (+ base j) (bf16-u16->f32 (u8-ref-u16-le row-u8 (* 2 j))))))
              (else
               (do ((j 0 (+ j 1))) ((= j hd))
                 (f32vector-set! out-f32 (+ base j) (f16-u16->f32 (u8-ref-u16-le row-u8 (* 2 j)))))))))))))
