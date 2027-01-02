;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Algebraic Property-Based Tests for ADR-0246 Shannon Predictive Entropy
;;; Law & Maxwell's Demon Observer Cost Guard (`std/algorithms/entropy-tree-governor.ss`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor)

(export entropy-tree-governor-pure-pbt-test)

(def entropy-tree-governor-pure-pbt-test
  (test-suite "ADR-0246 Shannon Entropy Tree Governor Pure PBT"
    (test-case "Shannon entropy from probs & logits + 4-tier cascade classification"
      ;; Deterministic one-hot -> 0 bits -> tier0
      (let ((h0 (shannon-entropy-bits-from-probs (f32vector 1.0 0.0 0.0 0.0))))
        (check (fl<= h0 0.001) => #t)
        (check (classify-entropy-tier h0) => 'tier0-deterministic))
      ;; Uniform 4-way -> exactly 2.0 bits -> tier2-prose-manifold
      (let ((h2 (shannon-entropy-bits-from-probs (f32vector 0.25 0.25 0.25 0.25))))
        (check (fl< (flabs (fl- h2 2.0)) 0.01) => #t)
        (check (classify-entropy-tier h2) => 'tier2-prose-manifold))
      ;; Logits softmax uniform 2-way -> 1.0 bits -> tier1-low-entropy-copy
      (let ((hl (shannon-entropy-bits-from-logits (f32vector 5.0 5.0))))
        (check (fl< (flabs (fl- hl 1.0)) 0.01) => #t)
        (check (classify-entropy-tier hl) => 'tier1-low-entropy-copy))
      ;; High surprisal & non-finite fail-closed -> tier3-high-surprisal
      (check (classify-entropy-tier 4.0) => 'tier3-high-surprisal)
      (check (classify-entropy-tier +nan.0) => 'tier3-high-surprisal))

    (test-case "Maxwell's Demon observer cost guard & exact tree gain monotonicity"
      ;; Admissible: obs=0.05 <= 0.25 * (2.0/3.0) = 0.1667, net-gain = 3.0/1.05 > 1.0
      (check (entropy-observer-admissible? 0.05 3.0 1.0 0.25) => #t)
      ;; Inadmissible: obs=0.40 exceeds Maxwell's Demon ceiling
      (check (entropy-observer-admissible? 0.40 1.4 1.42 0.25) => #f)
      ;; Inadmissible: E[L] <= 1.0 or non-finite or negative obs
      (check (entropy-observer-admissible? 0.01 1.0 1.0 0.25) => #f)
      (check (entropy-observer-admissible? -0.01 3.0 1.0 0.25) => #f)
      (check (entropy-observer-admissible? +nan.0 3.0 1.0 0.25) => #f)
      ;; Exact E[L] = 1 + 0.8 + 0.5 = 2.3 and MoE penalty reduces node score
      (let ((el (entropy-tree-expected-length (f32vector 1.0 0.8 0.5) 3)))
        (check (fl< (flabs (fl- el 2.3)) 0.01) => #t))
      (check (fl< (entropy-tree-score-node 0.8 4 0.25)
                  (entropy-tree-score-node 0.8 0 0.25)) => #t))

    (test-case "Greedy optimal tree builder deduplicates siblings and tracks branches"
      (let ((toks (make-s32vector 6 0))
            (pars (make-s32vector 6 0))
            (pis  (make-f32vector 6 0.0)))
        (let-values (((n el br)
                      (entropy-build-optimal-tree!
                        100
                        '((-1 10 0.9 0) (-1 10 0.8 0) (-1 20 0.7 1) (0 30 0.85 0))
                        4 1.0 0.1 toks pars pis)))
          (check n => 4)
          (check (s32vector-ref toks 0) => 100)
          (check (s32vector-ref pars 0) => -1)
          (check (fl> el 2.5) => #t)
          (check (fx>= br 1) => #t))))

    (test-case "Width selector, asymmetric silicon entropy EWMA, cold-probe gate & BPAT"
      (let ((gov (create-entropy-tree-governor 2380000000.0 #f #f 0.08 0.04 0.25)))
        ;; High surprisal + weak children -> falls back to B=1
        (let ((d-hi (entropy-governor-select-width
                      gov 4.5 (f32vector 1.0 0.2 0.1 0.05) 4 8 (lambda (_b) 0.4))))
          (check (entropy-width-decision-chosen-width d-hi) => 1)
          (check (entropy-width-decision-tier d-hi) => 'tier3-high-surprisal))
        ;; Low entropy + strong children + low obs -> admits B > 1 with BPAT ratio < 1.0
        (let ((d-lo (entropy-governor-select-width
                      gov 0.2 (f32vector 1.0 0.95 0.92 0.90) 4 8 (lambda (_b) 0.02))))
          (check (fx> (entropy-width-decision-chosen-width d-lo) 1) => #t)
          (check (fl< (entropy-width-decision-bpat-ratio d-lo) 1.0) => #t))
        ;; Short path-probs vector (`plen < max-width`) MUST clamp `lim = (fxmin cap plen)` safely
        (let ((d-short (entropy-governor-select-width
                         gov 0.2 (f32vector 1.0 0.95) 4 8 (lambda (_b) 0.02))))
          (check (fx>= (entropy-width-decision-chosen-width d-short) 1) => #t)
          (check (fl<= (entropy-width-decision-expected-l d-short) 2.0) => #t))
        ;; Moderate live silicon entropy (`2.5 bits` in Tier 2) enters geometric-series branch:
        ;; weak unigram (`match-len=1`) has `E[L] ~= 1.277 < tau(4)*(1+eps) ~= 1.29`, so MUST be rejected
        (let ((gov-mid (create-entropy-tree-governor 2380000000.0 #f #f 0.08 0.04 0.25)))
          (entropy-governor-observe-silicon-entropy! gov-mid 2.5)
          (check (entropy-governor-admit-cold-probe? gov-mid 1 4 #f #f) => #f)
          ;; Strong bigram (`match-len=2`) under calm entropy (`0.5 bits`) is admitted
          (let ((gov-calm (create-entropy-tree-governor 2380000000.0 #f #f 0.08 0.04 0.25)))
            (entropy-governor-observe-silicon-entropy! gov-calm 0.5)
            (check (entropy-governor-admit-cold-probe? gov-calm 2 4 #f #f) => #t)))
        ;; Live silicon entropy spike snaps immediately; weak bigram cold probe throttled while trigram admitted
        (check (fl>= (entropy-governor-observe-silicon-entropy! gov 4.2) 4.2) => #t)
        (check (entropy-governor-admit-cold-probe? gov 2 4 #f #f) => #f)
        (check (entropy-governor-admit-cold-probe? gov 3 4 #f #f) => #t)
        (check (entropy-governor-admit-cold-probe? gov 1 4 #t #f) => #t)
        ;; Observe B=1 and B=4 waves -> BPAT strictly drops below B=1 bytes & stats report positive obs-time-ratio
        (entropy-governor-observe-wave! gov 1 1 16.7 0.0 2380000000.0 0.0 1.0)
        (entropy-governor-observe-wave! gov 4 4 30.0 0.5 3200000000.0 1000000.0 3.6)
        (check (fl< (entropy-governor-bpat-bytes gov) 2380000000.0) => #t)
        (check (fl> (entropy-governor-bpat-gb gov) 0.0) => #t)
        (let ((st (entropy-governor-stats gov)))
          (check (fl> (cdr (assq 'obs-time-ratio st)) 0.0) => #t))
        ;; Reset clears counters cleanly
        (entropy-governor-reset! gov)
        (check (entropy-tree-governor-waves-observed gov) => 0)))))
