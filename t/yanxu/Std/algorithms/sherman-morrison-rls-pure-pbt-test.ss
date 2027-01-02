;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for:
;;;   `std/algorithms/sherman-morrison-rls.ss`

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/sherman-morrison-rls)

(export sherman-morrison-rls-pure-pbt-test)

(def sherman-morrison-rls-pure-pbt-test
  (test-suite "sherman-morrison-rls-pure-pbt-test"
    (test-case "constructor clamps forgetting and reg-lambda and initializes diagonal P"
      (let ((st-low  (make-rls-projector 3 2 forgetting: 0.1 reg-lambda: 0.0))
            (st-high (make-rls-projector 2 1 forgetting: 1.5 reg-lambda: 2.0)))
        (check (rls-projector-state-forgetting st-low) => 0.5)
        (check (rls-projector-state-forgetting st-high) => 1.0)
        (check (fl= (rls-projector-state-init-inv-reg st-low) (/ 1.0 1.0e-6)) => #t)
        (check (fl= (rls-projector-state-init-inv-reg st-high) 0.5) => #t)
        (check (rls-projector-state-updates st-low) => 0)
        ;; Diagonal entries = invd, off-diagonal = 0.0
        (let ((P (rls-projector-state-P st-high)))
          (check (fl= (f64vector-ref P 0) 0.5) => #t)
          (check (fl= (f64vector-ref P 1) 0.0) => #t)
          (check (fl= (f64vector-ref P 2) 0.0) => #t)
          (check (fl= (f64vector-ref P 3) 0.5) => #t))))

    (test-case "rank-1 Sherman-Morrison update converges, keeps P symmetric & PD, and resets cleanly"
      ;; True linear map: y0 = 2*x0 - 3*x1, y1 = -1*x0 + 4*x1
      (let* ((st  ((.@ ShermanMorrisonRlsProjector. make-state) 2 2 forgetting: 0.99 reg-lambda: 0.01))
             (out (make-f64vector 2 99.0))
             (xs  (list (f64vector 1.0 0.0) (f64vector 0.0 1.0)
                        (f64vector 2.0 1.0) (f64vector -1.0 3.0)
                        (f64vector 1.5 -2.0) (f64vector 3.0 2.0)))
             (e-first #f)
             (e-last  #f))
        ;; Initial prediction with zero W and sparse x = (0.0, 2.0) clears stale out
        ((.@ ShermanMorrisonRlsProjector. predict!) st (f64vector 0.0 2.0) out)
        (check (fl= (f64vector-ref out 0) 0.0) => #t)
        (check (fl= (f64vector-ref out 1) 0.0) => #t)
        ;; Run 3 passes over samples
        (let loop ((k 0))
          (when (< k 18)
            (let* ((x  (list-ref xs (modulo k (length xs))))
                   (x0 (f64vector-ref x 0))
                   (x1 (f64vector-ref x 1))
                   (y  (f64vector (- (* 2.0 x0) (* 3.0 x1))
                                  (+ (* -1.0 x0) (* 4.0 x1))))
                   (err ((.@ ShermanMorrisonRlsProjector. update!) st x y)))
              (unless e-first (set! e-first err))
              (set! e-last err))
            (loop (+ k 1))))
        (check (rls-projector-state-updates st) => 18)
        (check (fl> e-first 1.0) => #t)
        (check (fl< e-last 1.0e-4) => #t)
        ;; Check predicted output on test point (2.0, -1.0) -> (7.0, -6.0)
        ((.@ ShermanMorrisonRlsProjector. predict!) st (f64vector 2.0 -1.0) out)
        (check (fl< (flabs (fl- (f64vector-ref out 0) 7.0)) 1.0e-2) => #t)
        (check (fl< (flabs (fl- (f64vector-ref out 1) -6.0)) 1.0e-2) => #t)
        ;; Check symmetry and diagonal positive-definiteness of P
        (let ((P (rls-projector-state-P st)))
          (check (fl= (f64vector-ref P 1) (f64vector-ref P 2)) => #t)
          (check (fl>= (f64vector-ref P 0) 1.0e-6) => #t)
          (check (fl>= (f64vector-ref P 3) 1.0e-6) => #t)
          (check (fl<= (f64vector-ref P 0) 1.0e4) => #t)
          (check (fl<= (f64vector-ref P 3) 1.0e4) => #t))
        ;; Diagonal cap guard under low forgetting factor & zero feature vector
        (let ((st-cap (make-rls-projector 2 1 forgetting: 0.5 reg-lambda: 1.0e-6)))
          (rls-projector-update! st-cap (f64vector 0.0 0.0) (f64vector 1.0))
          (let ((Pc (rls-projector-state-P st-cap)))
            (check (fl<= (f64vector-ref Pc 0) 1.0e4) => #t)
            (check (fl>= (f64vector-ref Pc 0) 1.0e-6) => #t)))
        ;; Reset zeroes W, restores diagonal P, resets updates = 0
        ((.@ ShermanMorrisonRlsProjector. reset!) st)
        (check (rls-projector-state-updates st) => 0)
        ((.@ ShermanMorrisonRlsProjector. predict!) st (f64vector 2.0 -1.0) out)
        (check (fl= (f64vector-ref out 0) 0.0) => #t)
        (check (fl= (f64vector-ref out 1) 0.0) => #t)
        (check (fl= (f64vector-ref (rls-projector-state-P st) 0) 100.0) => #t)
        (check (fl= (f64vector-ref (rls-projector-state-P st) 1) 0.0) => #t)
        (check (.@ ShermanMorrisonRlsProjector. feature-name) => 'sherman-morrison-rls-projector)
        (check (.@ ShermanMorrisonRlsProjector. zero-ulp-exact?) => #t)))))
