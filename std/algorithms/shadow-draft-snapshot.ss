;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Immutable Double-Buffered Shadow Draft Snapshot, Numerical Finite Guard,
;;; UMA Quota Clamp, Flat Bigram Table, and Lock-Free Top-2 Predictor
;;; (`std/algorithms/shadow-draft-snapshot.ss`).

(export
  +shadow-draft-max-bytes+
  +shadow-draft-max-bg-uma-pct+
  +shadow-draft-default-dim+
  +shadow-draft-default-cap+
  +shadow-draft-holdout-cap+
  +shadow-bigram-slots+
  (struct-out shadow-draft-snapshot)
  shadow-uma-quota-clamp
  shadow-snapshot-footprint-bytes
  shadow-f64vector-all-finite?
  shadow-snapshot-all-finite?
  shadow-make-empty-snapshot
  shadow-f64vector-clone
  shadow-s32vector-clone
  shadow-u32vector-clone
  shadow-u64vector-clone
  shadow-hash-clone-eqv
  shadow-init-identity-f64
  shadow-normalize-f64!
  shadow-matvec-f64!
  shadow-bigram-insert!
  shadow-bigram-lookup
  shadow-predict-top2-from-arrays
  shadow-eval-holdout-acc-bp)

(def +shadow-draft-max-bytes+      33554432) ;; 32 MiB hard upper bound
(def +shadow-draft-max-bg-uma-pct+ 5)        ;; <= 5% background UMA share (>= 95% GPU)
(def +shadow-draft-default-dim+    64)
(def +shadow-draft-default-cap+    2048)
(def +shadow-draft-holdout-cap+    64)
(def +shadow-bigram-slots+         4096)     ;; 64 KiB flat open-addressed bigram table
(def +shadow-bigram-mask+          4095)
(def +shadow-bigram-probe+         4)

;; Clamp background UMA quota strictly into `[0, 5]` (`>= 95%` GPU UMA share).
(def (shadow-uma-quota-clamp (req-pct : :fixnum)) => :fixnum
  (cond
    ((fx< req-pct 0) 0)
    ((fx> req-pct +shadow-draft-max-bg-uma-pct+) +shadow-draft-max-bg-uma-pct+)
    (else req-pct)))

(def (shadow-snapshot-footprint-bytes (latent-dim : :fixnum) (active-cap : :fixnum)) => :fixnum
  (+ (* latent-dim latent-dim 8)
     (* active-cap latent-dim 8)
     (* active-cap 8)
     (* +shadow-bigram-slots+ 16)))

(def (shadow-f64vector-all-finite? (v : :f64vector)) => :boolean
  (let ((n (f64vector-length v)))
    (let lp ((i 0))
      (if (fx>= i n)
        #t
        (let ((x (f64vector-ref v i)))
          (if (and (flonum? x) (finite? x))
            (lp (fx+ i 1))
            #f))))))

(def (shadow-f64vector-clone (src : :f64vector))
  (let* ((n (f64vector-length src)) (dst (make-f64vector n 0.0)))
    (subf64vector-move! src 0 n dst 0)
    dst))

(def (shadow-s32vector-clone (src : :s32vector))
  (let* ((n (s32vector-length src)) (dst (make-s32vector n 0)))
    (subs32vector-move! src 0 n dst 0)
    dst))

(def (shadow-u32vector-clone (src : :u32vector))
  (let* ((n (u32vector-length src)) (dst (make-u32vector n 0)))
    (subu32vector-move! src 0 n dst 0)
    dst))

(def (shadow-u64vector-clone (src : :u64vector))
  (let* ((n (u64vector-length src)) (dst (make-u64vector n 0)))
    (subu64vector-move! src 0 n dst 0)
    dst))

(def (shadow-hash-clone-eqv ht)
  (let ((out (make-hash-table-eqv)))
    (hash-for-each (lambda (k v) (hash-put! out k v)) ht)
    out))

(def (shadow-init-identity-f64 (d : :fixnum))
  (let ((w (make-f64vector (fx* d d) 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i d) w)
      (f64vector-set! w (fx+ (fx* i d) i) 1.0))))

(def (shadow-normalize-f64! (v : :f64vector) (d : :fixnum))
  (let ((ss (let lp ((j 0) (a 0.0))
              (if (fx>= j d) a
                (let ((x (f64vector-ref v j)))
                  (lp (fx+ j 1) (fl+ a (fl* x x))))))))
    (when (and (finite? ss) (fl> ss 1.0e-12))
      (let ((inv (fl/ 1.0 (flsqrt ss))))
        (do ((j 0 (fx+ j 1))) ((fx>= j d))
          (f64vector-set! v j (fl* (f64vector-ref v j) inv)))))))

(def (shadow-matvec-f64! (w : :f64vector) (x : :f64vector) (out : :f64vector) (d : :fixnum))
  (do ((r 0 (fx+ r 1))) ((fx>= r d))
    (let ((row (fx* r d)))
      (let lp ((c 0) (acc 0.0))
        (if (fx>= c d)
          (f64vector-set! out r acc)
          (lp (fx+ c 1)
              (fl+ acc (fl* (f64vector-ref w (fx+ row c))
                            (f64vector-ref x c)))))))))

(def (%bigram-key (a : :fixnum) (b : :fixnum)) => :fixnum
  (let* ((ua (fxand a #x0FFFFFFF))
         (ub (fxand b #x0FFFFFFF))
         (k  (fxior (fxarithmetic-shift-left ua 28) ub)))
    (if (fx= k 0) 1 k)))

(def (%bigram-hash-idx (k : :fixnum)) => :fixnum
  (let* ((lo (fxand k #x0FFFFFFF))
         (hi (fxarithmetic-shift-right k 28))
         (h  (fxxor (fx* lo 26544357) (fx* hi 16777619))))
    (fxand (fxxor h (fxarithmetic-shift-right h 16)) +shadow-bigram-mask+)))

(def (shadow-bigram-insert! (keys : :u64vector) (nxts : :s32vector) (cnts : :u32vector)
                            (a : :fixnum) (b : :fixnum) (nxt : :fixnum))
  (let* ((k (%bigram-key a b)) (base (%bigram-hash-idx k)))
    (let lp ((p 0) (weak-idx -1) (weak-c #x7fffffff))
      (if (fx>= p +shadow-bigram-probe+)
        (when (fx>= weak-idx 0)
          (u64vector-set! keys weak-idx k)
          (s32vector-set! nxts weak-idx nxt)
          (u32vector-set! cnts weak-idx 1))
        (let* ((idx (fxand (fx+ base p) +shadow-bigram-mask+))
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

(def (shadow-bigram-lookup (keys : :u64vector) (nxts : :s32vector) (cnts : :u32vector)
                           (a : :fixnum) (b : :fixnum) (min-cnt : :fixnum))
  (let* ((k (%bigram-key a b)) (base (%bigram-hash-idx k)))
    (let lp ((p 0))
      (if (fx>= p +shadow-bigram-probe+)
        #f
        (let* ((idx (fxand (fx+ base p) +shadow-bigram-mask+))
               (ek  (u64vector-ref keys idx)))
          (cond
            ((= ek 0) #f)
            ((= ek k)
             (and (fx>= (u32vector-ref cnts idx) min-cnt)
                  (s32vector-ref nxts idx)))
            (else (lp (fx+ p 1)))))))))

;; Immutable once published into `shadow-draft-head.active-box`.
(defstruct shadow-draft-snapshot
  ((gen             : :fixnum)
   (latent-dim      : :fixnum)
   (active-cap      : :fixnum)
   (n-active        : :fixnum)
   (w-trans         : :f64vector)
   (proto-toks      : :s32vector)
   (proto-vecs      : :f64vector)
   (proto-counts    : :u32vector)
   (bg-keys         : :u64vector)
   (bg-next         : :s32vector)
   (bg-counts       : :u32vector)
   tok->slot
   (holdout-acc-bp  : :fixnum)
   (finite?         : :boolean)
   (footprint-bytes : :fixnum))
  transparent: #t
  final: #t)

(def (shadow-snapshot-all-finite? (snap : shadow-draft-snapshot)) => :boolean
  (and (shadow-draft-snapshot-finite? snap)
       (shadow-f64vector-all-finite? (shadow-draft-snapshot-w-trans snap))
       (shadow-f64vector-all-finite? (shadow-draft-snapshot-proto-vecs snap))))

(def (shadow-make-empty-snapshot (d : :fixnum) (cap : :fixnum))
  (let ((fp (shadow-snapshot-footprint-bytes d cap)))
    (when (fx> fp +shadow-draft-max-bytes+)
      (error "shadow-draft-head exceeds 32 MiB cap" fp +shadow-draft-max-bytes+))
    (make-shadow-draft-snapshot
      0 d cap 0
      (shadow-init-identity-f64 d)
      (make-s32vector cap -1)
      (make-f64vector (fx* cap d) 0.0)
      (make-u32vector cap 0)
      (make-u64vector +shadow-bigram-slots+ 0)
      (make-s32vector +shadow-bigram-slots+ -1)
      (make-u32vector +shadow-bigram-slots+ 0)
      (make-hash-table-eqv)
      0 #t fp)))

;; Lock-free top-2 next token prediction from immutable snapshot arrays.
(def (shadow-predict-top2-from-arrays (d : :fixnum) (n-act : :fixnum)
                                      (w-trans : :f64vector) (ptoks : :s32vector)
                                      (pvecs : :f64vector) tok->slot
                                      (bg-keys : :u64vector) (bg-next : :s32vector)
                                      (bg-counts : :u32vector)
                                      (prev-tok : :fixnum) (cur-tok : :fixnum)
                                      sketch-opt (z-in : :f64vector) (z-pred : :f64vector))
  (let* ((bg-hit (and (fx>= prev-tok 0) (fx>= cur-tok 0)
                      (shadow-bigram-lookup bg-keys bg-next bg-counts prev-tok cur-tok 1)))
         (cslot  (and (fx>= cur-tok 0) (hash-get tok->slot cur-tok))))
    (cond
      ((fx<= n-act 0)
       (if bg-hit (values bg-hit -1) (values -1 -1)))
      ((and (not sketch-opt) (not cslot))
       (if bg-hit (values bg-hit -1) (values -1 -1)))
      (else
       (do ((j 0 (fx+ j 1))) ((fx>= j d))
         (let* ((hs (if (f64vector? sketch-opt) (f64vector-ref sketch-opt j) 0.0))
                (ps (if cslot (f64vector-ref pvecs (fx+ (fx* (:- cslot :fixnum) d) j)) 0.0))
                (v  (cond
                      ((and (f64vector? sketch-opt) cslot) (fl+ (fl* 0.65 hs) (fl* 0.35 ps)))
                      ((f64vector? sketch-opt) hs)
                      (else ps))))
           (f64vector-set! z-in j v)))
       (shadow-normalize-f64! z-in d)
       (shadow-matvec-f64! w-trans z-in z-pred d)
       (shadow-normalize-f64! z-pred d)
       (let lp ((i 0) (t1 -1) (s1 -inf.0) (t2 -1) (s2 -inf.0))
         (if (fx>= i n-act)
           (if (and bg-hit (not (fx= bg-hit t1)) (not (fx= bg-hit t2)) (fx< t1 0))
             (values bg-hit -1)
             (values t1 t2))
           (let* ((tk   (s32vector-ref ptoks i))
                  (base (fx* i d))
                  (cos  (let dp ((j 0) (a 0.0))
                          (if (fx>= j d) a
                            (dp (fx+ j 1)
                                (fl+ a (fl* (f64vector-ref pvecs (fx+ base j))
                                            (f64vector-ref z-pred j)))))))
                  (bb   (if (and bg-hit (fx= tk bg-hit)) 0.85 0.0))
                  (sc   (fl+ cos bb)))
             (cond
               ((not (finite? sc)) (lp (fx+ i 1) t1 s1 t2 s2))
               ((fl> sc s1) (lp (fx+ i 1) tk sc t1 s1))
               ((fl> sc s2) (lp (fx+ i 1) t1 s1 tk sc))
               (else        (lp (fx+ i 1) t1 s1 t2 s2))))))))))

;; Evaluate top-1 holdout acceptance in basis points (`0..10000`) over holdout ring.
(def (shadow-eval-holdout-acc-bp (d : :fixnum) (n-act : :fixnum)
                                 (w-trans : :f64vector) (ptoks : :s32vector)
                                 (pvecs : :f64vector) tok->slot
                                 (bg-keys : :u64vector) (bg-next : :s32vector)
                                 (bg-counts : :u32vector)
                                 (ring : :vector) (hlen : :fixnum))
  => :fixnum
  (if (fx<= hlen 0)
    0
    (let ((z-in (make-f64vector d 0.0)) (z-pred (make-f64vector d 0.0)))
      (let lp ((i 0) (hits 0))
        (if (fx>= i hlen)
          (quotient (fx* hits 10000) hlen)
          (let ((rec (vector-ref ring i)))
            (if (not (vector? rec))
              (lp (fx+ i 1) hits)
              (let-values (((t1 _t2)
                            (shadow-predict-top2-from-arrays
                              d n-act w-trans ptoks pvecs tok->slot
                              bg-keys bg-next bg-counts
                              (vector-ref rec 0) (vector-ref rec 1)
                              (vector-ref rec 3) z-in z-pred)))
                (lp (fx+ i 1) (if (fx= t1 (vector-ref rec 2)) (fx+ hits 1) hits))))))))))
