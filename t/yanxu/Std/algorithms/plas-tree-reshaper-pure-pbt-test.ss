;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Oracle for `std/algorithms/plas-tree-reshaper.ss`
;;; (`PlasSchedulerAndFairnessSafety.lean` + `plas_scheduler_fairness.qnt`).

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/algorithms/plas-tree-reshaper)

(export plas-tree-reshaper-pure-pbt-test)

(def (make-test-profile (ridge 16) (words 4) (backend "pure-cpu-test"))
  (.o ridge-batch: ridge
      expert-sketch-words: words
      backend-id: backend))

(def (make-cand tok orig parent depth surv bytes-list exp-ids (tag 'spec))
  (let ((sk (make-plas-sketch 4)))
    (for-each (lambda (e) (plas-sketch-set! sk e)) exp-ids)
    (make-draft-candidate
      tok orig parent depth surv (list->u8vector bytes-list) sk tag)))

(def plas-tree-reshaper-pure-pbt-test
  (test-suite "std/algorithms/plas-tree-reshaper pure PBT"

    (test-case "unboxed expert affinity sketches: popcnt, marginal, union, hamming"
      (let ((a (make-plas-sketch 4))
            (b (make-plas-sketch 4))
            (s0 (make-plas-sketch 0)))
        (check (u32vector-length s0) => 1)
        (check (plas-sketch-popcnt a) => 0)
        (plas-sketch-set! a 1)
        (plas-sketch-set! a 33)
        (plas-sketch-set! a 33)
        (plas-sketch-set! a -5)
        (check (plas-sketch-popcnt a) => 3)
        (plas-sketch-set! b 33)
        (plas-sketch-set! b 65)
        (plas-sketch-set! b 97)
        (check (plas-sketch-marginal-popcnt b a) => 2)
        (check (plas-sketch-marginal-popcnt a b) => 2)
        (check (plas-sketch-hamming a b) => 4)
        (let ((u (plas-sketch-union-copy a b))
              (u-diff (plas-sketch-union-copy (make-plas-sketch 2) b)))
          (check (plas-sketch-popcnt u) => 5)
          (check (plas-sketch-marginal-popcnt b u) => 0)
          (check (u32vector-length u-diff) => 4))
        (plas-sketch-union-into! a b)
        (check (plas-sketch-popcnt a) => 5)
        (check (plas-sketch-hamming a a) => 0)))

    (test-case "continuous tenant regime law & BW-amortized marginal-expert scoring"
      (let ((prof (make-test-profile 16 4 "cpu-b0")))
        (check (select-tenant-regime prof 1 8) => 'spare-reshape)
        (check (select-tenant-regime prof 2 8) => 'spare-reshape)
        (check (select-tenant-regime prof 3 8) => 'saturated-truncate)
        (let ((hot-score  (compute-bw-amortized-score 750 0 667.0 85.0))
              (cold-score (compute-bw-amortized-score 800 4 667.0 85.0))
              (zero-score (compute-bw-amortized-score -10 2 667.0 85.0)))
          (check (fl> hot-score cold-score) => #t)
          (check (fl= hot-score 750.0) => #t)
          (check (fl= zero-score 0.0) => #t))))

    (test-case "canonical slot sort is strictly permutation-invariant and drops orphans"
      (let* ((r0 (make-cand 10 0 -1 0 900 '(65) '(1)))
             (r1 (make-cand 20 1 -1 0 850 '(66) '(2)))
             (c0 (make-cand 30 2 0 1 800 '(65 66) '(1 3)))
             (c1 (make-cand 31 3 0 1 800 '(65) '(1 4)))
             (c2 (make-cand 32 4 0 1 800 '(65) '(1 5)))
             (c3 (make-cand 40 5 1 1 700 '(64) '(2 6)))
             (orphan (make-cand 99 6 777 1 999 '(65) '(9)))
             (fwd (list r0 r1 c0 c1 c2 c3 orphan))
             (rev (reverse fwd)))
        (let-values (((n1 p1) (canonical-sort-tree-nodes fwd))
                     ((n2 p2) (canonical-sort-tree-nodes rev)))
          (check (length n1) => 6)
          (check (map draft-candidate-token-id n1) => (map draft-candidate-token-id n2))
          (check (s32vector->list p1) => (s32vector->list p2))
          (check (map draft-candidate-token-id n1) => '(10 20 31 32 30 40))
          (check (s32vector->list p1) => '(-1 -1 0 0 0 1)))))

    (test-case "greedy BW-amortized reshape picks hot marginal-0 branch and saturates under cloud load"
      (let* ((prof (make-test-profile 8 4 "metal-sim"))
             (hot  (make-plas-sketch 4))
             (root (make-cand 1 0 -1 0 950 '(65) '(1)))
             (cold-hi (make-cand 2 1 0 1 800 '(66) '(10 11 12 13)))
             (hot-lo  (make-cand 3 2 0 1 750 '(67) '(1)))
             (weak    (make-cand 4 3 0 1 200 '(68) '(1)))
             (cands   (list root cold-hi hot-lo weak)))
        (plas-sketch-set! hot 1)
        ;; Spare single-user regime: budget=2 picks root + hot-lo (BW-amortized 750 > 529.9)
        (let ((b-spare (reshape-speculative-wave prof cands 2 1 42 hot 3)))
          (check (predraft-bundle-regime b-spare) => 'spare-reshape)
          (check (predraft-bundle-fresh? b-spare 42 "metal-sim") => #t)
          (check (predraft-bundle-fresh? b-spare 43 "metal-sim") => #f)
          (check (predraft-bundle-fresh? b-spare 42 "other") => #f)
          (check (predraft-bundle-freed-slots b-spare) => 3)
          (check (predraft-bundle-truncated-count b-spare) => 2)
          (let-values (((toks pars n) (pack-bundle-to-tree-vectors b-spare)))
            (check n => 2)
            (check (s32vector->list toks) => '(1 3))
            (check (s32vector->list pars) => '(-1 0))))
        ;; Saturated cloud regime: active-tenants=8, budget=4 -> load=32 > ridge=8, threshold >= 710
        ;; drops `weak` (200) and keeps high-survival candidates; custom base/exp overrides work too
        (let* ((thresh (.call CloudConfidenceTruncateReshaper. .effective-threshold prof 8 4))
               (b-cloud (reshape-speculative-wave prof cands 4 8 42 hot 0 500.0 100.0)))
          (check (fx>= thresh 710) => #t)
          (check (fx<= thresh 850) => #t)
          (check (predraft-bundle-regime b-cloud) => 'saturated-truncate)
          (check (member 4 (map draft-candidate-token-id (predraft-bundle-nodes b-cloud))) => #f)
          (check (fx>= (predraft-bundle-union-popcnt b-cloud) 1) => #t))
        ;; Tie-break between equal-score candidates at different depths (depth 1 vs depth 2)
        ;; MUST pick shallower depth 1 even if depth-2 node has smaller parent-orig (`0 < 1`)
        (let* ((rt0   (make-cand 10 0 -1 0 900 '(65) '(1)))
               (rt1   (make-cand 11 1 -1 0 900 '(66) '(1)))
               (d1-hi (make-cand 20 2 1 1 800 '(67) '(1)))
               (d2-lo (make-cand 21 3 0 2 800 '(64) '(1)))
               (btie  (reshape-speculative-wave prof (list rt0 rt1 d1-hi d2-lo) 3 1 9 hot)))
          (check (map draft-candidate-token-id (predraft-bundle-nodes btie)) => '(10 11 20)))))))
