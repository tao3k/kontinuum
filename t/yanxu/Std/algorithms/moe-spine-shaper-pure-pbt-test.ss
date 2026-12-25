;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Suite for Spine-First Narrow-Fork MoE
;;; Speculative Tree Shaper (`std/algorithms/moe-spine-shaper.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/moe-spine-shaper)

(export moe-spine-shaper-pure-pbt-test)

(def moe-spine-shaper-pure-pbt-test
  (test-suite "Std.Algorithms.moe-spine-shaper Pure PBT"
    (test-case "moe-spine-clamp-union-budget and create-moe-spine-shaper clamp bounds"
      (check (moe-spine-clamp-union-budget 0 8) => 1)
      (check (moe-spine-clamp-union-budget -5 8) => 1)
      (check (moe-spine-clamp-union-budget 6 8) => 6)
      (check (moe-spine-clamp-union-budget 12 8) => 8)
      (check (moe-spine-clamp-union-budget 9 6) => 6)
      (check (moe-spine-clamp-union-budget 4 20) => 4)
      (check (moe-spine-clamp-union-budget 20 20) => +moe-spine-default-union-budget+)
      (let ((sh-moe (create-moe-spine-shaper #t 4 64 16 4 5 -1.0))
            (sh-dns (create-moe-spine-shaper #f 4 64 20 20 2 12.0)))
        (check (moe-spine-shaper-union-budget sh-moe) => 8)
        (check (moe-spine-shaper-max-fork-width sh-moe) => 2)
        (check (moe-spine-shaper-baseline-b1-ms sh-moe) => 16.0)
        (check (moe-spine-shaper-union-budget sh-dns) => 20)
        (check (moe-spine-shaper-max-spine-depth sh-dns) => 16)
        (check (moe-spine-shaper-baseline-b1-ms sh-dns) => 12.0)))

    (test-case "moe-spine-count-distinct-experts deduplicates across lists"
      (check (moe-spine-count-distinct-experts '((0 1 2) (1 2 3) (3 4) #f (4 "bad"))) => 5)
      (check (moe-spine-count-distinct-experts '()) => 0))

    (test-case "moe-spine-shape-tree! enforces U<=8 MoE cap, spine-first priority, and fork width"
      (let* ((sh (create-moe-spine-shaper #t 4 64 8 4 2 16.0))
             (toks (make-s32vector 16 -1))
             (pars (make-s32vector 16 -1))
             ;; Root uses {0,1,2,3} (4 experts); spine depth 1..4 adds 1 new expert each -> U=8
             ;; Then forks that introduce new experts MUST be rejected (union-caps-enforced > 0),
             ;; while a fork reusing existing experts {0,1} MUST be admitted up to max-fork-width!
             (efn (lambda (depth tok is-fork?)
                    (cond
                      ((= depth 0) '(0 1 2 3))                    ;; 4 experts at root
                      ((not is-fork?) (list (+ 3 depth)))         ;; 4,5,6,7 -> U=8 after 4 spine steps
                      ((= tok 500) '(50 51))                      ;; blows U>8 -> rejected!
                      (else '(0 1))))))                           ;; reuses existing -> admitted!
        (let-values (((n u) (moe-spine-shape-tree!
                              sh 100
                              '(101 102 103 104)
                              '((0 . 500) (0 . 201) (0 . 201) (0 . 202) (1 . 301) (-1 . 9) (1 . -5))
                              16 toks pars efn)))
          ;; Root (0): child 101 (idx 1) + fork 201 (idx 5) => 2 children = max-fw;
          ;; dup (0 . 201) and 3rd child (0 . 202) rejected; (0 . 500) rejected by U>8;
          ;; (1 . 301) admitted (idx 6).
          (check u => 8)
          (check (<= u 8) => #t)
          (check n => 7)
          (check (s32vector-ref toks 0) => 100)
          (check (s32vector-ref pars 0) => -1)
          (check (s32vector-ref toks 1) => 101)
          (check (s32vector-ref pars 1) => 0)
          (check (> (moe-spine-shaper-union-caps-enforced sh) 0) => #t)
          (check (moe-spine-shaper-last-union-count sh) => 8))))

    (test-case "moe-spine-shape-tree! synthetic experts mode and dense mode"
      (let* ((sh-syn (create-moe-spine-shaper #t 4 64 6 4 2 16.0))
             (toks (make-s32vector 16 -1))
             (pars (make-s32vector 16 -1)))
        (let-values (((n u) (moe-spine-shape-tree!
                              sh-syn 10 '(11 12 13 14) '((0 . 21) (1 . 22)) 16 toks pars #f)))
          ;; Synthetic root uses 4 experts (0..3); depth 1 -> +1 (5); depth 2 -> +1 (6); depth 3 -> 7 > 6 stops!
          (check (<= u 6) => #t)
          (check n => 3)
          (check (> (moe-spine-shaper-union-caps-enforced sh-syn) 0) => #t)))
      (let* ((sh-dns (create-moe-spine-shaper #f 4 64 16 4 2 16.0))
             (toks (make-s32vector 16 -1))
             (pars (make-s32vector 16 -1)))
        (let-values (((n u) (moe-spine-shape-tree!
                              sh-dns 10 '(11 12 13) '((0 . 21) (1 . 22)) 16 toks pars #f)))
          (check u => 1)
          (check n => 6))))

    (test-case "moe-spine-beats-b1? exact conservation boundary"
      ;; 2 + 10 + 4*8 = 44 < 2*(10 + 4*4) = 52 -> #t
      (check (moe-spine-beats-b1? 2 10 4 4 8 2) => #t)
      ;; Equal boundary: 10 + 10 + 4*8 = 52 == 52 -> #f
      (check (moe-spine-beats-b1? 10 10 4 4 8 2) => #f)
      ;; Naive wide fork U=12: 2 + 10 + 4*12 = 60 >= 52 -> #f
      (check (moe-spine-beats-b1? 2 10 4 4 12 2) => #f))

    (test-case "moe-spine-record-wave-roi! shrinks on 2 slow waves, recovers on fast waves, and exposes telemetry"
      (let ((sh (create-moe-spine-shaper #t 4 64 8 4 2 16.0)))
        ;; Invalid inputs ignored
        (check (moe-spine-record-wave-roi! sh 0.0 2) => 4)
        (check (moe-spine-record-wave-roi! sh 10.0 0) => 4)
        ;; 1st slow wave: ms/tok = 20.0 >= 16.0 -> miss-streak=1, depth stays 4
        (check (moe-spine-record-wave-roi! sh 20.0 1) => 4)
        (check (moe-spine-shaper-miss-streak sh) => 1)
        ;; 2nd slow wave: ms/tok = 16.0 >= 16.0 -> miss-streak=2 -> shrink to 3, roi-shrinks=1
        (check (moe-spine-record-wave-roi! sh 16.0 1) => 3)
        (check (moe-spine-shaper-roi-shrinks sh) => 1)
        (check (moe-spine-shaper-miss-streak sh) => 0)
        ;; Fast wave with k-acc=2 and ms/tok = 10.0 < 0.90*16 = 14.4 -> recovers to 4
        (check (moe-spine-record-wave-roi! sh 20.0 2) => 4)
        (let ((tel (moe-spine-telemetry sh)))
          (check (hash-ref tel "is_moe") => #t)
          (check (hash-ref tel "union_budget") => 8)
          (check (hash-ref tel "effective_depth") => 4)
          (check (hash-ref tel "roi_shrinks") => 1)
          (check (> (hash-ref tel "ewma_wave_ms") 0.0) => #t))
        (check (.@ MoeSpineShaperBase. feature-name) => 'moe-spine-shaper)
        (check (.@ MoeSpineShaperBase. zero-ulp-exact?) => #t)))))
