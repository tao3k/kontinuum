;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Hermetic PBT for Exact 0-ULP Spherical-Cone Cauchy-Schwarz + Max-Stable
;;; Gumbel-Max Output-Head Pruning (`std/algorithms/spherical-cone-gumbel.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel)

(export spherical-cone-gumbel-pure-pbt-test)

(def spherical-cone-gumbel-pure-pbt-test
  (test-suite "Std.Algorithms: Pure Spherical-Cone Cauchy-Schwarz + Gumbel-Max Pruning PBT"

    (test-case "Coupled Murmur3 Gumbel, max-stable Gumbel, and top-down truncated Gumbel bounds"
      (check (fl= (murmur3-coupled-gumbel-f32 42 0 7 0.0) 0.0) => #t)
      (check (fl= (murmur3-coupled-gumbel-f32 42 0 7 -1.0) 0.0) => #t)
      (let ((g1 (murmur3-coupled-gumbel-f32 42 0 7 0.8))
            (g2 (murmur3-coupled-gumbel-f32 42 0 7 0.8))
            (g3 (murmur3-coupled-gumbel-f32 42 0 8 0.8)))
        (check (fl= g1 g2) => #t)
        (check (flfinite? g1) => #t)
        (check (not (fl= g1 g3)) => #t))
      ;; Max-stable Gumbel(T * ln(count), T): 0 at temp<=0 or count<=0, strictly increasing in count
      (check (fl= (gumbel-sample-max 8 0.0 0.5) 0.0) => #t)
      (check (fl= (gumbel-sample-max 0 1.0 0.5) 0.0) => #t)
      (let ((m1 (gumbel-sample-max 1 1.0 0.5))
            (m8 (gumbel-sample-max 8 1.0 0.5)))
        (check (fl> m8 m1) => #t))
      ;; Truncated Gumbel(0, T | <= max-val): exercises BOTH fl-logaddexp branches (a>=b and a<b)
      ;; and ALWAYS satisfies x <= max-val
      (check (fl= (gumbel-sample-truncated 2.0 0.0 0.5) 0.0) => #t)
      (let ((t-hi (gumbel-sample-truncated 5.0 1.0 0.25))
            (t-lo (gumbel-sample-truncated -5.0 1.0 0.75))
            ;; Extreme negative max-val (-1000.0): tests overflow guard `fl>= a b` in `fl-logaddexp`
            ;; (if flipped to `fl<`, `exp(+1000)` overflows to `+inf.0` -> non-finite result!)
            (t-ex (gumbel-sample-truncated -1000.0 1.0 0.5)))
        (check (fl<= t-hi 5.0) => #t)
        (check (fl<= t-lo -5.0) => #t)
        (check (flfinite? t-hi) => #t)
        (check (flfinite? t-lo) => #t)
        (check (flfinite? t-ex) => #t)
        (check (fl<= t-ex -1000.0) => #t)))

    (test-case "Spherical-cone index builder, empty-cone sentinel, Cauchy-Schwarz UB certification & exact survival"
      ;; 6 vocab rows, H=2, C=4 cones (cone 2 intentionally EMPTY!)
      ;; Cone 0: v=0 (10,0), v=1 (9,1)  -> high dot with h=(1,0)
      ;; Cone 1: v=2 (0,2),  v=3 (0,3)  -> mid dot with h=(1,0)
      ;; Cone 2: EMPTY
      ;; Cone 3: v=4 (-8,0), v=5 (-9,1) -> negative dot with h=(1,0)
      (let* ((w      (f32vector 10.0 0.0  9.0 1.0  0.0 2.0  0.0 3.0  -8.0 0.0  -9.0 1.0))
             (assign (u32vector 0 0 1 1 3 3))
             (idx    (build-spherical-cone-index-from-rows w 6 2 4 assign))
             (h      (f32vector 1.0 0.0))
             (eval-logit (lambda (v)
                           (fl+ (fl* (f32vector-ref h 0) (f32vector-ref w (fx* v 2)))
                                (fl* (f32vector-ref h 1) (f32vector-ref w (fx+ (fx* v 2) 1)))))))
        (check (spherical-cone-index-n-cones idx) => 4)
        (check (spherical-cone-index-vocab-size idx) => 6)
        ;; Verify certified Cauchy-Schwarz UB_c >= <h, w_v> at T=0 and empty cone UB == -inf.0
        (let-values (((ub0 gmax0 _st0) (compute-cone-upper-bounds idx h 0.0 12345)))
          (check (fl= (f64vector-ref ub0 2) -inf.0) => #t)
          (check (fl= (f64vector-ref gmax0 0) 0.0) => #t)
          (check (fl>= (f64vector-ref ub0 0) (eval-logit 0)) => #t)
          (check (fl>= (f64vector-ref ub0 0) (eval-logit 1)) => #t)
          (check (fl>= (f64vector-ref ub0 1) (eval-logit 2)) => #t)
          (check (fl>= (f64vector-ref ub0 3) (eval-logit 4)) => #t))
        ;; Boundary-inclusive survival filter: UB == gamma MUST survive, sorted descending
        (let ((ubs (f64vector 5.0 2.0 8.0 5.0)))
          (check (select-surviving-cones-exact ubs 5.0) => '(2 0 3))
          (check (select-surviving-cones-exact ubs 5.1) => '(2)))
        ;; Empty cone expansion returns (-1, -inf.0)
        (let-values (((ev es _est) (cone-expand-exact-gumbel-scores idx 2 eval-logit 0.0 0.0 99)))
          (check ev => -1)
          (check (fl= es -inf.0) => #t))
        ;; Exact T=0 branch-and-bound argmax matches brute force (v=0, score=10.0) AND prunes cones!
        (let ((res0 ((.@ SphericalConeGumbelPruner. exact-argmax) idx h eval-logit 0.0 777))
              (res-seed ((.@ SphericalConeGumbelPruner. exact-argmax)
                          idx h eval-logit 0.0 777 seed-candidates: '(1 0))))
          (check (cone-prune-result-winning-token res0) => 0)
          (check (fl< (flabs (fl- (cone-prune-result-winning-score res0) 10.0)) 1.0e-5) => #t)
          (check (fx> (cone-prune-result-skipped-cones res0) 0) => #t)
          (check (fx= (fx+ (cone-prune-result-opened-cones res0)
                           (cone-prune-result-skipped-cones res0)) 4) => #t)
          (check (cone-prune-result-winning-token res-seed) => 0)
          (check (fx> (cone-prune-result-skipped-cones res-seed) 0) => #t))
        ;; Exact T>0 coupled Gumbel-Max branch-and-bound returns valid token and conserves C cones
        (let ((res-t ((.@ SphericalConeGumbelPruner. exact-argmax) idx h eval-logit 0.7 13579)))
          (check (and (fx>= (cone-prune-result-winning-token res-t) 0)
                      (fx< (cone-prune-result-winning-token res-t) 6)) => #t)
          (check (flfinite? (cone-prune-result-winning-score res-t)) => #t)
          (check (fx= (fx+ (cone-prune-result-opened-cones res-t)
                           (cone-prune-result-skipped-cones res-t)) 4) => #t))
        ;; Exact T=0 seed-candidates warmup (`L310`): seed raises gamma before opening cones,
        ;; skipping cones whose UB < seed score!
        (let* ((w-sd  (f32vector 5.0 0.0  0.0 0.0  10.0 0.0))
               (a-sd  (u32vector 0 0 1))
               (i-sd  (build-spherical-cone-index-from-rows w-sd 3 2 2 a-sd))
               (ev-sd (lambda (v) (f32vector-ref w-sd (fx* v 2))))
               ;; Cone 0 has centroid (2.5,0) + radius 2.5 -> UB ~ 5.0; Cone 1 has centroid (10,0) -> UB ~ 10.0
               ;; Wait: give Cone 0 a wide radius so UB(0) > 10 > UB(1) while true max is in Cone 1 (v=2, score=10):
               ;; v=0: (14,0) -> score 2 via eval-logit; v=1: (-14,0) -> score 1; v=2: (9,0) -> score 10
               (w-sd2 (f32vector 14.0 0.0  -14.0 0.0  9.0 0.0))
               (i-sd2 (build-spherical-cone-index-from-rows w-sd2 3 2 2 a-sd))
               (ev-sd2 (lambda (v) (if (fx= v 2) 10.0 2.0)))
               (r-nos (cone-prune-result-opened-cones
                        ((.@ SphericalConeGumbelPruner. exact-argmax) i-sd2 h ev-sd2 0.0 1)))
               (r-yes ((.@ SphericalConeGumbelPruner. exact-argmax)
                        i-sd2 h ev-sd2 0.0 1 seed-candidates: '(2))))
          (check (cone-prune-result-winning-token r-yes) => 2)
          ;; With seed v=2 (score=10.0), Cone 1 (UB ~ 9.0 < 10.0) is skipped! Without seed, both cones open.
          (check r-nos => 2)
          (check (cone-prune-result-opened-cones r-yes) => 1)
          (check (cone-prune-result-skipped-cones r-yes) => 1)
          (check (cone-prune-result-winning-token
                   ((.@ SphericalConeGumbelPruner. exact-argmax) i-sd h ev-sd 0.0 1)) => 2))
        ;; Cross-cone T=0 tie-break favors lower vocab ID (`L340`):
        ;; Cone 0 holds v=1 with UB~8 (opened first); Cone 1 holds v=0 with UB~6 (opened second),
        ;; both have exact score 5.0 -> winning token MUST update from 1 to 0!
        (let* ((w-tie  (f32vector 6.0 0.0  8.0 0.0))
               (a-tie  (u32vector 1 0))
               (i-tie  (build-spherical-cone-index-from-rows w-tie 2 2 2 a-tie))
               (ev-tie (lambda (_v) 5.0))
               (r-tie  ((.@ SphericalConeGumbelPruner. exact-argmax) i-tie h ev-tie 0.0 1)))
          (check (cone-prune-result-winning-token r-tie) => 0)
          (check (.@ SphericalConeGumbelPruner. zero-ulp-exact?) => #t))))))
