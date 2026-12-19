;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Form Rank-1 Sherman-Morrison Recursive Least Squares (RLS)
;;; Online Latent/Residual Projector (`std/algorithms/sherman-morrison-rls.ss`).
;;;
;;; Formal Feature Name:        'sherman-morrison-rls-projector
;;; Formal Implementation Name: 'rank-one-sherman-morrison-forgetting-rls
;;;
;;; Mathematical Update (O(d^2 + d*m), zero backprop, guaranteed PD P_t):
;;;   Given feature x in R^d, target y in R^m, forgetting factor lambda in (0, 1]:
;;;     q = P * x
;;;     kappa = lambda + x^T * q
;;;     k = q / kappa
;;;     e = y - W^T * x
;;;     W <- W + k * e^T
;;;     P <- (1 / lambda) * (P - k * q^T)   [symmetrized + diagonal PD floor]
;;;
;;; Used by the L2 embedding-free latent micro-propagator to adapt online to
;;; live conversation phrasing while the GPU verifier locks 100% 0-ULP exactness.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects)

(export
  (struct-out rls-projector-state)
  make-rls-projector
  rls-projector-reset!
  rls-projector-predict!
  rls-projector-update!
  ShermanMorrisonRlsProjector.)

;; Compact flat-f64 RLS state:
;;   in-dim:    d
;;   out-dim:   m
;;   forgetting: lambda in (0.5, 1.0]
;;   init-inv-reg: delta^{-1} > 0
;;   P:         f64vector (d * d, symmetric positive-definite inverse covariance)
;;   W:         f64vector (d * m, row-major linear/residual weights)
;;   scratch-q: f64vector (d)
;;   scratch-k: f64vector (d)
;;   updates:   exact integer count of observed verified steps
(defstruct rls-projector-state
  (in-dim out-dim forgetting init-inv-reg P W scratch-q scratch-k updates)
  transparent: #t)

(def (make-rls-projector in-dim out-dim
                         forgetting: (forgetting 0.985)
                         reg-lambda: (reg-lambda 1.0))
  (let* ((lam  (max 0.5 (min 1.0 (exact->inexact forgetting))))
         (invd (/ 1.0 (max 1.0e-6 (exact->inexact reg-lambda))))
         (P    (make-f64vector (* in-dim in-dim) 0.0))
         (W    (make-f64vector (* in-dim out-dim) 0.0))
         (sq   (make-f64vector in-dim 0.0))
         (sk   (make-f64vector in-dim 0.0)))
    (let lp ((i 0))
      (when (< i in-dim)
        (f64vector-set! P (+ (* i in-dim) i) invd)
        (lp (+ i 1))))
    (make-rls-projector-state in-dim out-dim lam invd P W sq sk 0)))

(def (rls-projector-reset! st)
  (let ((d    (rls-projector-state-in-dim st))
        (m    (rls-projector-state-out-dim st))
        (invd (rls-projector-state-init-inv-reg st))
        (P    (rls-projector-state-P st))
        (W    (rls-projector-state-W st)))
    (f64vector-fill! P 0.0)
    (f64vector-fill! W 0.0)
    (let lp ((i 0))
      (when (< i d)
        (f64vector-set! P (+ (* i d) i) invd)
        (lp (+ i 1))))
    (set! (rls-projector-state-updates st) 0)
    st))

;; Predict `out-f64[0..m-1] = W^T * x-f64[0..d-1]` (zero allocation!).
(def (rls-projector-predict! st x-f64 out-f64)
  (let ((d (rls-projector-state-in-dim st))
        (m (rls-projector-state-out-dim st))
        (W (rls-projector-state-W st)))
    (let lp-j ((j 0))
      (when (< j m)
        (f64vector-set! out-f64 j 0.0)
        (lp-j (+ j 1))))
    (let lp-i ((i 0))
      (when (< i d)
        (let ((xi (f64vector-ref x-f64 i))
              (row (* i m)))
          (when (not (fl= xi 0.0))
            (let lp-j ((j 0))
              (when (< j m)
                (f64vector-set! out-f64 j
                                (fl+ (f64vector-ref out-f64 j)
                                     (fl* xi (f64vector-ref W (+ row j)))))
                (lp-j (+ j 1))))))
        (lp-i (+ i 1))))
    out-f64))

(def +p-diag-floor+ 1.0e-6)
(def +p-diag-cap+   1.0e4)

;; Closed-form Rank-1 Sherman-Morrison update from verified `(x-f64, y-f64)`.
;; Returns the squared L2 pre-update prediction error `||y - W^T x||_2^2`.
(def (rls-projector-update! st x-f64 y-f64)
  (let* ((d       (rls-projector-state-in-dim st))
         (m       (rls-projector-state-out-dim st))
         (lam     (rls-projector-state-forgetting st))
         (inv-lam (fl/ 1.0 lam))
         (P       (rls-projector-state-P st))
         (W       (rls-projector-state-W st))
         (q       (rls-projector-state-scratch-q st))
         (k       (rls-projector-state-scratch-k st)))
    ;; 1. q = P * x and kappa = lambda + x^T * q
    (let ((kappa
            (let lp-i ((i 0) (xq 0.0))
              (if (>= i d) (fl+ lam xq)
                (let* ((row (* i d))
                       (qi  (let lp-j ((j 0) (s 0.0))
                              (if (>= j d) s
                                (lp-j (+ j 1)
                                      (fl+ s (fl* (f64vector-ref P (+ row j))
                                                  (f64vector-ref x-f64 j))))))))
                  (f64vector-set! q i qi)
                  (lp-i (+ i 1) (fl+ xq (fl* (f64vector-ref x-f64 i) qi))))))))
      (let ((inv-kappa (fl/ 1.0 (if (fl> kappa 1.0e-12) kappa 1.0e-12))))
        ;; 2. Kalman gain k = q / kappa
        (let lp-i ((i 0))
          (when (< i d)
            (f64vector-set! k i (fl* (f64vector-ref q i) inv-kappa))
            (lp-i (+ i 1))))
        ;; 3. Update W <- W + k * (y - W^T * x)^T and compute residual norm^2
        (let ((err-sq
                (let lp-j ((j 0) (es 0.0))
                  (if (>= j m) es
                    (let* ((pred (let lp-i ((i 0) (s 0.0))
                                   (if (>= i d) s
                                     (lp-i (+ i 1)
                                           (fl+ s (fl* (f64vector-ref x-f64 i)
                                                       (f64vector-ref W (+ (* i m) j))))))))
                           (ej   (fl- (f64vector-ref y-f64 j) pred)))
                      (let lp-i ((i 0))
                        (when (< i d)
                          (let ((idx (+ (* i m) j)))
                            (f64vector-set! W idx
                                            (fl+ (f64vector-ref W idx)
                                                 (fl* (f64vector-ref k i) ej))))
                          (lp-i (+ i 1))))
                      (lp-j (+ j 1) (fl+ es (fl* ej ej))))))))
          ;; 4. Symmetrized P <- (1/lambda) * (P - k * q^T) with diagonal PD guard
          (let lp-i ((i 0))
            (when (< i d)
              (let ((ki  (f64vector-ref k i))
                    (row (* i d)))
                (let lp-j ((j i))
                  (when (< j d)
                    (let* ((idx-ij (+ row j))
                           (idx-ji (+ (* j d) i))
                           (raw    (fl* inv-lam
                                        (fl- (f64vector-ref P idx-ij)
                                             (fl* ki (f64vector-ref q j)))))
                           (val    (if (= i j)
                                     (flmax +p-diag-floor+ (flmin +p-diag-cap+ raw))
                                     raw)))
                      (f64vector-set! P idx-ij val)
                      (when (not (= i j))
                        (f64vector-set! P idx-ji val)))
                    (lp-j (+ j 1)))))
              (lp-i (+ i 1))))
          (set! (rls-projector-state-updates st) (+ (rls-projector-state-updates st) 1))
          err-sq)))))

(.def (ShermanMorrisonRlsProjector. self [AlgorithmEngineBase.])
  feature-name: 'sherman-morrison-rls-projector
  implementation-name: 'rank-one-sherman-morrison-forgetting-rls
  zero-ulp-exact?: #t
  make-state: (lambda (in-dim out-dim
                       forgetting: (forgetting 0.985)
                       reg-lambda: (reg-lambda 1.0))
                (make-rls-projector in-dim out-dim
                                    forgetting: forgetting
                                    reg-lambda: reg-lambda))
  reset!: (lambda (st) (rls-projector-reset! st))
  predict!: (lambda (st x out) (rls-projector-predict! st x out))
  update!: (lambda (st x y) (rls-projector-update! st x y)))
