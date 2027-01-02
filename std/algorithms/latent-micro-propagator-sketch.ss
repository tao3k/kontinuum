;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bounds Guards, Zero-Copy Signed Orthogonal Slice Sketching, Normalization &
;;; 56-Bit L2 Bigram Key/Hash Helpers
;;; (`std/algorithms/latent-micro-propagator-sketch.ss`).
;;;
;;; Modular companion to `std/algorithms/latent-micro-propagator.ss`.

(declare (block) (standard-bindings) (extended-bindings))

(export
  +latent-default-dim+
  +latent-default-active-cap+
  +latent-bigram-slots+
  +latent-bigram-mask+
  +latent-bigram-probe+
  +latent-max-tree-nodes+
  latent-propagator-dims-valid?
  latent-sketch-bounds-valid?
  %normalize-f64-inplace!
  %bigram-key
  %bigram-hash-idx
  %bigram-observe-vecs!
  %bigram-query-vecs
  latent-sketch-hidden-slice-into!
  latent-sketch-hidden-into!)

(def +latent-default-dim+        64)
(def +latent-default-active-cap+ 2048)
(def +latent-bigram-slots+       4096) ; power of two: 4096 * 16B = 64 KiB in L2
(def +latent-bigram-mask+        4095)
(def +latent-bigram-probe+       4)
(def +latent-max-tree-nodes+     64)

(def (latent-propagator-dims-valid? latent-dim active-cap) => :boolean
  (if (and (fixnum? latent-dim) (fixnum? active-cap)
           (fx>= latent-dim 16) (fx<= latent-dim 128)
           (fx>= active-cap 64) (fx<= active-cap 8192))
    #t #f))

(def (latent-sketch-bounds-valid? h-len off H out-len d) => :boolean
  (if (and (fixnum? h-len) (fixnum? off) (fixnum? H) (fixnum? out-len) (fixnum? d)
           (fx>= off 0) (fx> H 0) (fx<= H (fx- h-len off))
           (fx> d 0) (fx<= d out-len))
    #t #f))

(def (%normalize-f64-inplace! (vec : :f64vector) (base : :fixnum) (d : :fixnum)) => :void
  (let ((ss (let slp ((j 0) (a 0.0))
              (if (fx>= j d) a
                (let ((v (f64vector-ref vec (fx+ base j))))
                  (slp (fx+ j 1) (fl+ a (fl* v v))))))))
    (when (fl> ss 1.0e-12)
      (let ((inv (fl/ 1.0 (flsqrt ss))))
        (do ((j 0 (fx+ j 1))) ((fx>= j d))
          (let ((idx (fx+ base j)))
            (f64vector-set! vec idx (fl* (f64vector-ref vec idx) inv))))))))

;; Zero-allocation 56-bit fixnum bigram key & probe hash (zero bignum boxing).
(def (%bigram-key (a : :fixnum) (b : :fixnum))
  (let* ((ua (fxand a #x0FFFFFFF))
         (ub (fxand b #x0FFFFFFF))
         (k  (fxior (fxarithmetic-shift-left ua 28) ub)))
    (if (fx= k 0) 1 k)))

(def (%bigram-hash-idx (k : :fixnum))
  (let* ((lo (fxand k #x0FFFFFFF))
         (hi (fxarithmetic-shift-right k 28))
         (h  (fxxor (fx* lo 26544357) (fx* hi 16777619))))
    (fxand (fxxor h (fxarithmetic-shift-right h 16)) +latent-bigram-mask+)))

(def (%bigram-observe-vecs! (keys : :u64vector) (nxts : :s32vector) (cnts : :u32vector)
                            (a : :fixnum) (b : :fixnum) (nxt : :fixnum))
  (let* ((k    (%bigram-key a b))
         (base (%bigram-hash-idx k)))
    (let lp ((p 0) (weak-idx -1) (weak-c #x7fffffff))
      (if (fx>= p +latent-bigram-probe+)
        (when (fx>= weak-idx 0)
          (u64vector-set! keys weak-idx k)
          (s32vector-set! nxts weak-idx nxt)
          (u32vector-set! cnts weak-idx 1))
        (let* ((idx (fxand (fx+ base p) +latent-bigram-mask+))
               (ek  (u64vector-ref keys idx)))
          (cond
           ((= ek 0)
            (u64vector-set! keys idx k)
            (s32vector-set! nxts idx nxt)
            (u32vector-set! cnts idx 1))
           ((= ek k)
            (let ((cur-n (s32vector-ref nxts idx))
                  (cur-c (u32vector-ref cnts idx)))
              (if (fx= cur-n nxt)
                (u32vector-set! cnts idx (fxmin 65535 (fx+ cur-c 1)))
                (if (fx<= cur-c 1)
                  (begin
                    (s32vector-set! nxts idx nxt)
                    (u32vector-set! cnts idx 1))
                  (u32vector-set! cnts idx (fx- cur-c 1))))))
           (else
            (let ((c (u32vector-ref cnts idx)))
              (if (fx< c weak-c)
                (lp (fx+ p 1) idx c)
                (lp (fx+ p 1) weak-idx weak-c))))))))))

(def (%bigram-query-vecs (keys : :u64vector) (nxts : :s32vector) (cnts : :u32vector)
                         (a : :fixnum) (b : :fixnum) (min-cnt : :fixnum))
  (let* ((k    (%bigram-key a b))
         (base (%bigram-hash-idx k)))
    (let lp ((p 0))
      (if (fx>= p +latent-bigram-probe+)
        #f
        (let* ((idx (fxand (fx+ base p) +latent-bigram-mask+))
               (ek  (u64vector-ref keys idx)))
          (cond
           ((= ek 0) #f)
           ((= ek k)
            (and (fx>= (u32vector-ref cnts idx) min-cnt)
                 (s32vector-ref nxts idx)))
           (else (lp (fx+ p 1)))))))))

;; Safe fail-closed bounds guard + zero-copy loop-interchanged signed strided-block
;; orthogonal sketch (`h-f32[off..off+H) -> unit-norm R^d`).
(def (%latent-sketch-hidden-slice-unsafe! (h-f32 : :f32vector) (off : :fixnum) (H : :fixnum)
                                          (out-f64 : :f64vector) (d : :fixnum))
  (declare (not safe))
  (let* ((stride32? (##fx= (##fxand d 31) 0))
         (d2 (##fx+ d d)) (d3 (##fx+ d2 d)) (d4 (##fx+ d2 d2))
         (d5 (##fx+ d4 d)) (d6 (##fx+ d4 d2)) (d7 (##fx+ d4 d3)) (d8 (##fx+ d4 d4))
         (H-unroll (##fx- H d7)))
    (let lp-j ((j 0) (ss 0.0))
      (if (##fx>= j d)
        (let ((inv (if (##fl> ss 1.0e-12) (##fl/ 1.0 (##flsqrt ss)) 0.0)))
          (let lp-n ((k 0))
            (if (##fx>= k d) out-f64
              (begin
                (##f64vector-set! out-f64 k (##fl* (##f64vector-ref out-f64 k) inv))
                (lp-n (##fx+ k 1))))))
        (let ((acc
               (if stride32?
                 (let ((pos-first? (##fx= (##fxand (##fxarithmetic-shift-right j 4) 1) 0)))
                   (let lp-u ((i j) (blk 0) (acc 0.0))
                     (if (##fx< i H-unroll)
                       (let* ((p (##fx+ off i))
                              (delta (##fl- (##fl+ (##fl- (##fl+ (##fl- (##fl+ (##fl- (##f32vector-ref h-f32 p)
                                                                                      (##f32vector-ref h-f32 (##fx+ p d)))
                                                                               (##f32vector-ref h-f32 (##fx+ p d2)))
                                                                        (##f32vector-ref h-f32 (##fx+ p d3)))
                                                                 (##f32vector-ref h-f32 (##fx+ p d4)))
                                                          (##f32vector-ref h-f32 (##fx+ p d5)))
                                                   (##f32vector-ref h-f32 (##fx+ p d6)))
                                            (##f32vector-ref h-f32 (##fx+ p d7)))))
                         (lp-u (##fx+ i d8) (##fx+ blk 8)
                               (if pos-first? (##fl+ acc delta) (##fl- acc delta))))
                       (let lp-rem ((i i) (blk blk) (acc acc))
                         (if (##fx>= i H) acc
                           (let ((v (##f32vector-ref h-f32 (##fx+ off i))))
                             (lp-rem (##fx+ i d) (##fx+ blk 1)
                                     (if (##fx= (##fxand (##fx+ blk (##fxarithmetic-shift-right i 4)) 1) 0)
                                       (##fl+ acc v) (##fl- acc v)))))))))
                 (let lp-i ((i j) (blk 0) (acc 0.0))
                   (if (##fx>= i H) acc
                     (let ((v (##f32vector-ref h-f32 (##fx+ off i))))
                       (lp-i (##fx+ i d) (##fx+ blk 1)
                             (if (##fx= (##fxand (##fx+ blk (##fxarithmetic-shift-right i 4)) 1) 0)
                               (##fl+ acc v) (##fl- acc v)))))))))
          (##f64vector-set! out-f64 j acc)
          (lp-j (##fx+ j 1) (##fl+ ss (##fl* acc acc))))))))

(def (latent-sketch-hidden-slice-into! (h-f32 : :f32vector) (off : :fixnum) (H : :fixnum)
                                       (out-f64 : :f64vector) (d : :fixnum))
  (unless (latent-sketch-bounds-valid? (f32vector-length h-f32) off H (f64vector-length out-f64) d)
    (error "latent-sketch-hidden-slice-into!: out-of-bounds slice"
           off H (f32vector-length h-f32) d (f64vector-length out-f64)))
  (%latent-sketch-hidden-slice-unsafe! h-f32 off H out-f64 d))

(def (latent-sketch-hidden-into! (h-f32 : :f32vector) (H : :fixnum)
                                 (out-f64 : :f64vector) (d : :fixnum))
  (latent-sketch-hidden-slice-into! h-f32 0 H out-f64 d))
