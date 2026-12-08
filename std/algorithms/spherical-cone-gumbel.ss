;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Exact 0-ULP Spherical-Cone Cauchy-Schwarz + Max-Stable Gumbel-Max
;;; (A* Sampling) Output-Head Pruning (`std/algorithms/spherical-cone-gumbel.ss`).
;;;
;;; Formal Feature Name:        'spherical-cone-gumbel-pruning
;;; Formal Implementation Name: 'cauchy-schwarz-spherical-cone-max-stable-gumbel-astar
;;;
;;; Mathematical Guarantees (0-ULP Bit-Exact at T=0, Distribution-Exact at T>0):
;;;   1. Partition vocab rows {w_0, ..., w_{V-1}} into C disjoint cones S_c with
;;;      centroid mu_c and rigorous Euclidean radius
;;;        R_c >= max_{v in S_c} ||w_v - mu_c||_2 * (1 + eps_rel) + eps_abs.
;;;      By Cauchy-Schwarz, for EVERY hidden state h and EVERY v in S_c:
;;;        <h, w_v> <= <h, mu_c> + ||h||_2 * R_c = UB_c(h).
;;;   2. By Max-Stability of i.i.d. Gumbel(0, T) noise (T > 0; G = 0 at T = 0):
;;;        G_{max, c} = max_{v in S_c} G_v ~ Gumbel(T * ln |S_c|, T).
;;;      Thus every v in S_c satisfies:
;;;        <h, w_v> + G_v <= UB_c(h) + G_{max, c}.
;;;      Any cone whose upper bound < gamma (certified lower bound from opened
;;;      cones) CANNOT contain argmax_v (<h, w_v> + G_v) and is skipped from
;;;      DRAM with strictly ZERO approximation error.
;;;   3. Inside an opened cone S_c with sampled maximum M = G_{max, c}, one
;;;      uniformly chosen v* in S_c takes G_{v*} = M and every other v takes
;;;      exact top-down truncated Gumbel(0, T | <= M):
;;;        G_v = -T * logaddexp(-M/T, ln(-ln U_v)),  U_v ~ Uniform(0, 1).
;;;      Coupled deterministic SplitMix64 seeding guarantees identical Gumbel
;;;      realizations across speculative drafter and GPU verifier.

(import (only-in :clan/poo/object .def)
        "../contracts/objects.ss")

(export
  (struct-out spherical-cone-index)
  (struct-out cone-prune-result)
  splitmix64-step
  splitmix64-uniform-open01
  murmur3-coupled-gumbel-f32
  gumbel-sample-max
  gumbel-sample-truncated
  build-spherical-cone-index-from-rows
  compute-cone-upper-bounds
  select-surviving-cones-exact
  cone-expand-exact-gumbel-scores
  SphericalConeGumbelPruner.)

;; -------------------------------------------------------------------------
;; 1. Data Structures
;; -------------------------------------------------------------------------

;; Offline/load-time clustered LM-Head cone metadata (SLC-resident, ~1-2 MiB).
;;   n-cones:      C (e.g. 256 or 512)
;;   hidden-dim:   H
;;   vocab-size:   V
;;   centroids:    f32vector of length C * H (row-major mu_c)
;;   radii:        f32vector of length C (rigorous R_c >= max ||w_v - mu_c||_2)
;;   cone-offsets: u32vector of length C + 1 (CSR offsets into member-ids)
;;   member-ids:   u32vector of length V (vocab token IDs grouped per cone)
(defstruct spherical-cone-index
  (n-cones hidden-dim vocab-size centroids radii cone-offsets member-ids)
  transparent: #t)

;; Exact branch-and-bound result for one hidden vector h.
(defstruct cone-prune-result
  (winning-token winning-score opened-cones skipped-cones evaluated-tokens total-vocab)
  transparent: #t)

;; -------------------------------------------------------------------------
;; 2. Deterministic Coupled SplitMix64 PRNG & Numerically Stable Gumbel Math
;; -------------------------------------------------------------------------

(def +u64-mask+ #xffffffffffffffff)
(def +u53-scale+ (/ 1.0 9007199254740992.0)) ;; 2^-53

(def (splitmix64-step state)
  (let* ((s  (bitwise-and (+ state #x9e3779b97f4a7c15) +u64-mask+))
         (z1 (bitwise-and (* (bitwise-xor s (arithmetic-shift s -30)) #xbf58476d1ce4e5b9) +u64-mask+))
         (z2 (bitwise-and (* (bitwise-xor z1 (arithmetic-shift z1 -27)) #x94d049bb133111eb) +u64-mask+))
         (z3 (bitwise-xor z2 (arithmetic-shift z2 -31))))
    (values z3 s)))

;; Uniform draw strictly in (0, 1) with 53-bit precision (never 0.0 or 1.0).
(def (splitmix64-uniform-open01 state)
  (let-values (((z next-s) (splitmix64-step state)))
    (let ((u53 (arithmetic-shift z -11)))
      (values (* (+ (exact->inexact u53) 0.5) +u53-scale+) next-s))))

;; Exact 32-bit Murmur3 coupled Gumbel(0, temp) noise — bit-identical to GPU
;; `mg_coupled_gumbel_f32` across Metal/CUDA/ROCm/Ascend/Vulkan & CPU P-Core drafter!
(def (murmur3-coupled-gumbel-f32 (seed : :fixnum) (batch-slot : :fixnum)
                                 (vocab-id : :fixnum) (temp : :flonum))
  => :flonum
  (if (fl<= temp 0.0)
    0.0
    (let* ((m32 (lambda (x) (bitwise-and x #xFFFFFFFF)))
           (h0  (m32 (bitwise-xor
                       (bitwise-xor (m32 seed) (m32 (* batch-slot #x9E3779B9)))
                       (m32 (* (+ vocab-id 1) #x85EBCA6B)))))
           (h1  (m32 (* (bitwise-xor h0 (arithmetic-shift h0 -16)) #x85EBCA6B)))
           (h2  (m32 (* (bitwise-xor h1 (arithmetic-shift h1 -13)) #xC2B2AE35)))
           (h3  (m32 (bitwise-xor h2 (arithmetic-shift h2 -16))))
           (u   (flmax 1.0e-7 (flmin 0.9999999
                                     (fl* (exact->inexact (arithmetic-shift h3 -8))
                                          5.9604644775390625e-8)))))
      (fl* (fl- temp) (fllog (fl- (fllog u)))))))

;; Numerically stable log(exp(a) + exp(b)) without overflow/underflow.
(def (fl-logaddexp a b)
  (if (fl>= a b)
    (fl+ a (fllog (fl+ 1.0 (flexp (fl- b a)))))
    (fl+ b (fllog (fl+ 1.0 (flexp (fl- a b)))))))

;; Exact Max-Stable Gumbel(T * ln(count), T) draw for a cone of size `count`.
;; At `temp <= 0.0` (greedy 0-ULP), returns exact 0.0.
(def (gumbel-sample-max count temp u-open01)
  (if (or (fl<= temp 0.0) (<= count 0))
    0.0
    (let ((loc (fl* temp (fllog (exact->inexact count)))))
      (fl- loc (fl* temp (fllog (fl- (fllog u-open01))))))))

;; Exact conditional truncated Gumbel(0, T | G <= max-val):
;;   x = -T * logaddexp(-max-val / T, ln(-ln(U))) <= max-val.
(def (gumbel-sample-truncated max-val temp u-open01)
  (if (fl<= temp 0.0)
    0.0
    (let* ((neg-m-over-t (fl/ (fl- max-val) temp))
           (log-neg-log-u (fllog (fl- (fllog u-open01))))
           (x (fl- (fl* temp (fl-logaddexp neg-m-over-t log-neg-log-u)))))
      (if (fl> x max-val) max-val x))))

;; -------------------------------------------------------------------------
;; 3. Spherical-Cone Index Builder (Exact Rigorous Radius with Rounding Guard)
;; -------------------------------------------------------------------------

(def +radius-rel-guard+ 1.00002)
(def +radius-abs-guard+ 1.0e-4)

;; Build exact `spherical-cone-index` from dense row-major f32 weights `w-f32`
;; (length `V * H`) and explicit per-token cone assignment `assign-u32` (length `V`,
;; values in `0 .. C-1`). Every cone's radius R_c is certified >= max ||w_v - mu_c||_2.
(def (build-spherical-cone-index-from-rows w-f32 vocab-size hidden-dim n-cones assign-u32)
  (let* ((counts   (make-u32vector n-cones 0))
         (offsets  (make-u32vector (+ n-cones 1) 0))
         (cursors  (make-u32vector n-cones 0))
         (members  (make-u32vector vocab-size 0))
         (cent-f64 (make-f64vector (* n-cones hidden-dim) 0.0))
         (cent-f32 (make-f32vector (* n-cones hidden-dim) 0.0))
         (radii    (make-f32vector n-cones 0.0)))
    ;; Pass 1: count members & accumulate FP64 centroids
    (let lp-v ((v 0))
      (when (< v vocab-size)
        (let ((c (u32vector-ref assign-u32 v)))
          (u32vector-set! counts c (+ (u32vector-ref counts c) 1))
          (let ((w-base (* v hidden-dim))
                (c-base (* c hidden-dim)))
            (let lp-d ((d 0))
              (when (< d hidden-dim)
                (f64vector-set! cent-f64 (+ c-base d)
                                (fl+ (f64vector-ref cent-f64 (+ c-base d))
                                     (f32vector-ref w-f32 (+ w-base d))))
                (lp-d (+ d 1))))))
        (lp-v (+ v 1))))
    ;; Pass 2: build CSR offsets & finalize f32 centroids
    (let lp-c ((c 0) (acc 0))
      (when (< c n-cones)
        (u32vector-set! offsets c acc)
        (u32vector-set! cursors c acc)
        (let ((cnt (u32vector-ref counts c)))
          (when (> cnt 0)
            (let ((inv (fl/ 1.0 (exact->inexact cnt)))
                  (c-base (* c hidden-dim)))
              (let lp-d ((d 0))
                (when (< d hidden-dim)
                  (f32vector-set! cent-f32 (+ c-base d)
                                  (fl* (f64vector-ref cent-f64 (+ c-base d)) inv))
                  (lp-d (+ d 1))))))
          (lp-c (+ c 1) (+ acc cnt)))))
    (u32vector-set! offsets n-cones vocab-size)
    ;; Pass 3: populate CSR member-ids & compute exact max Euclidean radius
    ;; against the stored f32 centroid (eliminating centroid-rounding drift!)
    (let lp-v ((v 0))
      (when (< v vocab-size)
        (let* ((c      (u32vector-ref assign-u32 v))
               (pos    (u32vector-ref cursors c))
               (w-base (* v hidden-dim))
               (c-base (* c hidden-dim)))
          (u32vector-set! members pos v)
          (u32vector-set! cursors c (+ pos 1))
          (let ((sq (let lp-d ((d 0) (s 0.0))
                      (if (>= d hidden-dim) s
                        (let ((diff (fl- (f32vector-ref w-f32 (+ w-base d))
                                         (f32vector-ref cent-f32 (+ c-base d)))))
                          (lp-d (+ d 1) (fl+ s (fl* diff diff))))))))
            (let ((rad (fl+ (fl* (flsqrt sq) +radius-rel-guard+) +radius-abs-guard+)))
              (when (fl> rad (f32vector-ref radii c))
                (f32vector-set! radii c rad)))))
        (lp-v (+ v 1))))
    (make-spherical-cone-index n-cones hidden-dim vocab-size cent-f32 radii offsets members)))

;; -------------------------------------------------------------------------
;; 4. Exact Cone Upper Bounds + Max-Stable Gumbel-Max Branch-and-Bound
;; -------------------------------------------------------------------------

;; Compute exact Cauchy-Schwarz + Max-Stable Gumbel upper bounds for all C cones:
;;   UB_c = <h, mu_c> + ||h||_2 * R_c + G_{max, c}.
;; Returns `(values ub-f64 gmax-f64 next-prng-state)`.
(def (compute-cone-upper-bounds idx h-f32 temp prng-state)
  (let* ((C     (spherical-cone-index-n-cones idx))
         (H     (spherical-cone-index-hidden-dim idx))
         (cents (spherical-cone-index-centroids idx))
         (rads  (spherical-cone-index-radii idx))
         (offs  (spherical-cone-index-cone-offsets idx))
         (t-fl  (exact->inexact temp))
         (h-norm (flsqrt
                   (let lp ((d 0) (s 0.0))
                     (if (>= d H) s
                       (let ((x (f32vector-ref h-f32 d)))
                         (lp (+ d 1) (fl+ s (fl* x x))))))))
         (ub-vec   (make-f64vector C 0.0))
         (gmax-vec (make-f64vector C 0.0)))
    (let lp-c ((c 0) (st prng-state))
      (if (>= c C)
        (values ub-vec gmax-vec st)
        (let ((cnt (- (u32vector-ref offs (+ c 1)) (u32vector-ref offs c))))
          (if (<= cnt 0)
            (begin
              (f64vector-set! ub-vec c -inf.0)
              (f64vector-set! gmax-vec c 0.0)
              (lp-c (+ c 1) st))
            (let* ((c-base (* c H))
                   (dot (let lp-d ((d 0) (s 0.0))
                          (if (>= d H) s
                            (lp-d (+ d 1)
                                  (fl+ s (fl* (f32vector-ref h-f32 d)
                                              (f32vector-ref cents (+ c-base d))))))))
                   (rad (f32vector-ref rads c)))
              (let-values (((u next-st) (if (fl> t-fl 0.0)
                                          (splitmix64-uniform-open01 st)
                                          (values 0.5 st))))
                (let ((gmax (gumbel-sample-max cnt t-fl u)))
                  (f64vector-set! gmax-vec c gmax)
                  (f64vector-set! ub-vec c (fl+ dot (fl* h-norm rad) gmax))
                  (lp-c (+ c 1) next-st))))))))))

(def (%merge-desc a b)
  (cond ((null? a) b)
        ((null? b) a)
        ((fl> (cdar a) (cdar b)) (cons (car a) (%merge-desc (cdr a) b)))
        (else (cons (car b) (%merge-desc a (cdr b))))))

(def (%sort-desc xs)
  (if (or (null? xs) (null? (cdr xs)))
    xs
    (let split ((slow xs) (fast (cdr xs)) (left '()))
      (if (or (null? fast) (null? (cdr fast)))
        (%merge-desc (%sort-desc (cons (car slow) left))
                     (%sort-desc (cdr slow)))
        (split (cdr slow) (cddr fast) (cons (car slow) left))))))

;; Given precomputed `ub-f64` and a certified lower bound `gamma`, return the
;; list of surviving cone IDs whose `UB_c >= gamma`, sorted descending by UB_c.
(def (select-surviving-cones-exact ub-f64 gamma)
  (let* ((C (f64vector-length ub-f64))
         (g (exact->inexact gamma))
         (survivors
           (let lp ((c 0) (acc '()))
             (if (>= c C) acc
               (let ((u (f64vector-ref ub-f64 c)))
                 (if (fl>= u g)
                   (lp (+ c 1) (cons (cons c u) acc))
                   (lp (+ c 1) acc)))))))
    (map car (%sort-desc survivors))))

;; Expand a single opened cone `c` given exact logits callback `(eval-logit v)`
;; and its sampled cone maximum `gmax`. Returns `(values best-tok best-score next-st)`.
(def (cone-expand-exact-gumbel-scores idx c eval-logit gmax temp prng-state)
  (let* ((offs    (spherical-cone-index-cone-offsets idx))
         (members (spherical-cone-index-member-ids idx))
         (lo      (u32vector-ref offs c))
         (hi      (u32vector-ref offs (+ c 1)))
         (cnt     (- hi lo))
         (t-fl    (exact->inexact temp)))
    (if (<= cnt 0)
      (values -1 -inf.0 prng-state)
      (let-values (((argmax-offset st0)
                    (if (fl> t-fl 0.0)
                      (let-values (((z ns) (splitmix64-step prng-state)))
                        (values (modulo z cnt) ns))
                      (values -1 prng-state))))
        (let lp ((k 0) (st st0) (best-v -1) (best-s -inf.0))
          (if (>= k cnt)
            (values best-v best-s st)
            (let* ((v     (u32vector-ref members (+ lo k)))
                   (logit (exact->inexact (eval-logit v))))
              (if (fl<= t-fl 0.0)
                (if (or (< best-v 0) (fl> logit best-s)
                        (and (fl= logit best-s) (< v best-v)))
                  (lp (+ k 1) st v logit)
                  (lp (+ k 1) st best-v best-s))
                (if (= k argmax-offset)
                  (let ((sc (fl+ logit gmax)))
                    (if (or (< best-v 0) (fl> sc best-s))
                      (lp (+ k 1) st v sc)
                      (lp (+ k 1) st best-v best-s)))
                  (let-values (((u ns) (splitmix64-uniform-open01 st)))
                    (let ((sc (fl+ logit (gumbel-sample-truncated gmax t-fl u))))
                      (if (or (< best-v 0) (fl> sc best-s))
                        (lp (+ k 1) ns v sc)
                        (lp (+ k 1) ns best-v best-s)))))))))))))

;; Full exact A* branch-and-bound argmax over all C cones (strictly 0-ULP!).
;; Opens cones in descending order of UB_c + G_{max, c}; halts immediately
;; once the next cone's upper bound is strictly below the incumbent `gamma`.
(def (cone-branch-and-bound-argmax idx h-f32 eval-logit temp prng-state
                                   seed-candidates: (seed-candidates '()))
  (let-values (((ub-vec gmax-vec st1) (compute-cone-upper-bounds idx h-f32 temp prng-state)))
    (let* ((C      (spherical-cone-index-n-cones idx))
           (offs   (spherical-cone-index-cone-offsets idx))
           (order  (select-surviving-cones-exact ub-vec -inf.0))
           ;; Optional T=0 draft-candidate warmup raises gamma immediately before opening cones!
           (init-best
             (if (and (fl<= (exact->inexact temp) 0.0) (pair? seed-candidates))
               (let lp ((cs seed-candidates) (bv -1) (bs -inf.0))
                 (if (null? cs) (cons bv bs)
                   (let* ((v (car cs))
                          (sc (exact->inexact (eval-logit v))))
                     (if (or (< bv 0) (fl> sc bs) (and (fl= sc bs) (< v bv)))
                       (lp (cdr cs) v sc)
                       (lp (cdr cs) bv bs)))))
               (cons -1 -inf.0))))
      (let lp ((cs order)
               (st st1)
               (best-v (car init-best))
               (best-s (cdr init-best))
               (opened 0)
               (evald (if (fl<= (exact->inexact temp) 0.0) (length seed-candidates) 0)))
        (if (null? cs)
          (make-cone-prune-result best-v best-s opened (- C opened)
                                  evald (spherical-cone-index-vocab-size idx))
          (let* ((c  (car cs))
                 (ub (f64vector-ref ub-vec c)))
            ;; STRICT EXACT PRUNING CONDITION: since `order` is descending in UB,
            ;; if `ub < best-s`, NO remaining cone can beat `best-s`!
            (if (fl< ub best-s)
              (make-cone-prune-result best-v best-s opened (- C opened)
                                      evald (spherical-cone-index-vocab-size idx))
              (let ((cnt (- (u32vector-ref offs (+ c 1)) (u32vector-ref offs c))))
                (let-values (((cv cs-val st-next)
                              (cone-expand-exact-gumbel-scores
                                idx c eval-logit (f64vector-ref gmax-vec c) temp st)))
                  (if (or (< best-v 0) (fl> cs-val best-s)
                          (and (fl= cs-val best-s) (>= cv 0) (< cv best-v)))
                    (lp (cdr cs) st-next cv cs-val (+ opened 1) (+ evald cnt))
                    (lp (cdr cs) st-next best-v best-s (+ opened 1) (+ evald cnt))))))))))))

(.def (SphericalConeGumbelPruner. self [AlgorithmEngineBase.])
  feature-name: 'spherical-cone-gumbel-pruning
  implementation-name: 'cauchy-schwarz-spherical-cone-max-stable-gumbel-astar
  zero-ulp-exact?: #t
  build-index: (lambda (w-f32 V H C assign-u32)
                 (build-spherical-cone-index-from-rows w-f32 V H C assign-u32))
  upper-bounds: (lambda (idx h-f32 temp seed)
                  (compute-cone-upper-bounds idx h-f32 temp seed))
  surviving-cones: (lambda (ub-f64 gamma)
                     (select-surviving-cones-exact ub-f64 gamma))
  exact-argmax: (lambda (idx h-f32 eval-logit temp seed
                             seed-candidates: (seed-candidates '()))
                  (cone-branch-and-bound-argmax
                    idx h-f32 eval-logit temp seed
                    seed-candidates: seed-candidates)))
