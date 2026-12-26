;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Red-Team Unit Tests for:
;;;   1. Context-Match-Guarded Neural-Drafter Dominance (`aux-preempt-context-match-admissible?`)
;;;   2. Batch-Bounded Attention-Split Subtag Normalization (`mimo-flash-effective-subtag-for-batch`)
;;;   3. Non-Recurrent Causal-Padded Single-Wave Prefill & Wide Prefill Closure
;;;      (`causal-padded-prefill-width`, `dflash-causal-padded-tap-rows`,
;;;       `inram-ind-cache-prefill-width?`, `inram-ind-cache-stage-slot-clone-key-admissible?`)
;;;   4. Pipeline Overshoot Rollback Boundedness (`pipeline-overshoot-rollback-pos`)

(import :std/test
        (only-in :tao3k/kontinuum/std/decoding/objects
                 aux-preempt-context-match-admissible?
                 mimo-flash-effective-subtag-for-batch
                 causal-padded-prefill-width
                 dflash-causal-padded-tap-rows
                 dyadic-causal-prefill-decompose
                 prefill-effective-anchor-pos
                 inram-ind-cache-prefill-width?
                 inram-ind-cache-stage-slot-clone-key-admissible?
                 pipeline-overshoot-rollback-pos))

(export neural-drafter-dominance-force-close-and-prefill-closure-test)

(def neural-drafter-dominance-force-close-and-prefill-closure-test
  (test-suite "neural-drafter-dominance-force-close-and-prefill-closure"

    (test-case "short context match never hijacks active healthy neural drafter"
      (for-each
        (lambda (ml)
          (for-each
            (lambda (aux-n)
              (for-each
                (lambda (pf?)
                  (check (aux-preempt-context-match-admissible?
                           aux-n ml 6 5 #t #t pf? #f #t)
                         => #f))
                '(#f #t)))
            '(2 4 6 8 12)))
        '(0 1 2 3 4)))

    (test-case "ready neural prefetch never discarded by non-Trace-JIT aux even with deep match"
      (for-each
        (lambda (ml)
          (check (aux-preempt-context-match-admissible? 8 ml 6 5 #t #t #t #f #t) => #f))
        '(5 6 8 12)))

    (test-case "deep context match without prefetch and verified Trace-JIT are admitted"
      (check (aux-preempt-context-match-admissible? 6 5 6 5 #t #t #f #f #t) => #t)
      (check (aux-preempt-context-match-admissible? 8 7 6 5 #t #t #f #f #t) => #t)
      (check (aux-preempt-context-match-admissible? 8 2 6 5 #t #t #f #t #t) => #t)
      (check (aux-preempt-context-match-admissible? 8 2 6 5 #t #t #t #t #t) => #t)
      (check (aux-preempt-context-match-admissible? 4 2 6 5 #t #t #t #t #t) => #f))

    (test-case "inactive or cooling-down neural drafter preserves aux fallback"
      (check (aux-preempt-context-match-admissible? 2 1 6 5 #f #t #f #f #t) => #t)
      (check (aux-preempt-context-match-admissible? 2 1 6 5 #t #f #f #f #t) => #t)
      (check (aux-preempt-context-match-admissible? 1 8 6 5 #f #f #f #f #t) => #f)
      (check (aux-preempt-context-match-admissible? 8 8 6 5 #f #f #f #f #f) => #f))

    (test-case "batch-bounded attention-split subtag normalizes to 0 above max-batch or compacted"
      (for-each
        (lambda (b)
          (for-each
            (lambda (p)
              (check (mimo-flash-effective-subtag-for-batch #f b 16 p) => 0)
              (check (mimo-flash-effective-subtag-for-batch #t b 16 p) => 0))
            '(0 1 2 4 8)))
        '(0 17 32 64 128 256))
      (for-each
        (lambda (b)
          (check (mimo-flash-effective-subtag-for-batch #f b 16 0) => 1)
          (check (mimo-flash-effective-subtag-for-batch #f b 16 1) => 1)
          (check (mimo-flash-effective-subtag-for-batch #f b 16 2) => 2)
          (check (mimo-flash-effective-subtag-for-batch #f b 16 4) => 4)
          (check (mimo-flash-effective-subtag-for-batch #t b 16 4) => 0))
        '(1 2 4 8 16)))

    (test-case "causal-padded single-wave prefill exactness, recurrent safety, and wide closure"
      ;; Non-recurrent In-RAM deltas pad cleanly into silicon-Pareto prewarmed widths
      (check (causal-padded-prefill-width #f #t 3) => 4)
      (check (inram-ind-cache-prefill-width? #t 4) => #t)
      (check (dflash-causal-padded-tap-rows 3 4) => 3)
      (for-each
        (lambda (n)
          (let ((w (causal-padded-prefill-width #f #t n)))
            (check w => 8)
            (check (inram-ind-cache-prefill-width? #t w) => #t)
            (check (dflash-causal-padded-tap-rows n w) => n)))
        '(5 6 7))
      (for-each
        (lambda (n)
          (let ((w (causal-padded-prefill-width #f #t n)))
            (check w => 16)
            (check (inram-ind-cache-prefill-width? #t w) => #t)
            (check (dflash-causal-padded-tap-rows n w) => n)))
        '(9 10 11 12 13 14 15))
      (for-each
        (lambda (n)
          (let ((w (causal-padded-prefill-width #f #t n)))
            (check w => 32)
            (check (inram-ind-cache-prefill-width? #t w) => #t)
            (check (dflash-causal-padded-tap-rows n w) => n)))
        '(25 26 27 28 29 30 31))
      ;; Exact dyadic widths, 17..24 (where 16 + padded(1..8) beats B=32), & recurrent models never pad
      (for-each
        (lambda (n)
          (check (causal-padded-prefill-width #f #t n) => n)
          (check (causal-padded-prefill-width #t #t n) => n)
          (check (causal-padded-prefill-width #f #f n) => n))
        '(1 2 4 8 16 17 20 22 24 32 64))
      (for-each
        (lambda (n)
          (check (causal-padded-prefill-width #t #t n) => n))
        '(3 5 6 7 9 10 14 15 25 27 31))
      ;; Silicon-Pareto dyadic-causal prefill decomposition & non-recurrent anchor coalescing
      (check (prefill-effective-anchor-pos #f 27 24) => 27)
      (check (prefill-effective-anchor-pos #t 27 24) => 24)
      (check (prefill-effective-anchor-pos #t 27 99) => 27)
      (check (dyadic-causal-prefill-decompose #f #t 27 512) => '(27))
      (check (dyadic-causal-prefill-decompose #f #t 22 512) => '(16 6))
      (check (dyadic-causal-prefill-decompose #f #t 24 512) => '(16 8))
      (check (dyadic-causal-prefill-decompose #f #t 14 512) => '(14))
      (check (dyadic-causal-prefill-decompose #f #t 3  512) => '(3))
      (check (dyadic-causal-prefill-decompose #f #t 35 512) => '(32 3))
      (check (dyadic-causal-prefill-decompose #f #t 207 512) => '(128 64 15))
      (check (dyadic-causal-prefill-decompose #t #t 27 512) => '(16 8 2 1))
      (do ((n 1 (+ n 1))) ((> n 64))
        (let ((cs (dyadic-causal-prefill-decompose #f #t n 512)))
          (check (apply + cs) => n)
          (when (<= n 31)
            (check (<= (length cs) 2) => #t))
          (for-each
            (lambda (c)
              (let ((w (causal-padded-prefill-width #f #t c)))
                (check (inram-ind-cache-prefill-width? #t w) => #t)))
            cs)))
      ;; Wide prefill closure covers 32 and 64 + bijective stage-slot clone
      (check (inram-ind-cache-prefill-width? #t 32) => #t)
      (check (inram-ind-cache-prefill-width? #t 64) => #t)
      (check (inram-ind-cache-prefill-width? #f 32) => #f)
      (check (inram-ind-cache-stage-slot-clone-key-admissible? 32 #f #f #t 65536 -1 10 11 10 11) => #t)
      (check (inram-ind-cache-stage-slot-clone-key-admissible? 64 #f #f #t 65536 -1 10 11 10 11) => #t)
      (check (inram-ind-cache-stage-slot-clone-key-admissible? 32 #t #f #t 65536 -1 10 11 10 11) => #f))

    (test-case "pipeline overshoot rollback handles stop-hook halt safely"
      (check (pipeline-overshoot-rollback-pos #t #f 523 518 180 703) => 698)
      (check (pipeline-overshoot-rollback-pos #t #f 518 518 180 698) => -1)
      (check (pipeline-overshoot-rollback-pos #t #t 523 518 180 703) => -1)
      (check (pipeline-overshoot-rollback-pos #f #f 523 518 180 703) => -1))))
