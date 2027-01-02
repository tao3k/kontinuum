;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Zero-Miss Prewarm & Dyadic Small-Delta Closure
;;; (`dev/proofs/lean/ShannonEntropyBpat/ZeroMissPrewarmAndDyadicPrefillLaw.lean`).

(import :std/test
        :tao3k/kontinuum/std/decoding/objects)

(export zero-miss-prewarm-and-dyadic-prefill-pbt-test)

(def (is-strictly-decreasing? xs)
  (or (null? xs)
      (null? (cdr xs))
      (and (fx> (car xs) (cadr xs))
           (is-strictly-decreasing? (cdr xs)))))

(def zero-miss-prewarm-and-dyadic-prefill-pbt-test
  (test-suite "zero-miss-prewarm-and-dyadic-prefill-pbt"

    (test-case "Section 1: Dyadic small-delta partition conserves sum and hits {1,2,4,8,16}"
      (check (dyadic-small-delta-prefill-chunks #t 0)  => '())
      (check (dyadic-small-delta-prefill-chunks #t 15) => '(8 4 2 1))
      (check (dyadic-small-delta-prefill-chunks #t 23) => '(16 4 2 1))
      (check (dyadic-small-delta-prefill-chunks #t 25) => '(16 8 1))
      (check (dyadic-small-delta-prefill-chunks #t 28) => '(16 8 4))
      (check (dyadic-small-delta-prefill-chunks #t 32) => '(32))
      (do ((n 1 (fx+ n 1))) ((fx> n 31))
        (let ((cs (dyadic-small-delta-prefill-chunks #t n)))
          (check (apply + cs) => n)
          (check (fx<= (length cs) 5) => #t)
          (check (is-strictly-decreasing? cs) => #t)
          (check (andmap (lambda (w) (inram-ind-cache-prefill-width? #t w)) cs) => #t)
          ;; Over-RAM never splits small deltas
          (check (dyadic-small-delta-prefill-chunks #f n) => (list n)))))

    (test-case "Section 2: In-RAM ind-cache prefill & single-token pruner body-only closure"
      (for-each (lambda (w) (check (inram-ind-cache-prefill-width? #t w) => #t))
                '(1 2 4 8 16))
      (for-each (lambda (w) (check (inram-ind-cache-prefill-width? #t w) => #f))
                '(0 3 5 6 7 9 12 15 32))
      (check (inram-ind-cache-prefill-width? #f 8) => #f)
      (check (inram-ind-cache-b1-pruner-admissible? #t 0)   => #f)
      (check (inram-ind-cache-b1-pruner-admissible? #t 1)   => #f)
      (check (inram-ind-cache-b1-pruner-admissible? #t 2)   => #t)
      (check (inram-ind-cache-b1-pruner-admissible? #t 180) => #t)
      (check (inram-ind-cache-b1-pruner-admissible? #f 180) => #f))

    (test-case "Section 3: Super32 / Split-K mode-tag requirement across KV horizons"
      (check (shortlist-prewarm-mode-tag-required? #t 0)    => #f)
      (check (shortlist-prewarm-mode-tag-required? #t 127)  => #f)
      (check (shortlist-prewarm-mode-tag-required? #t 128)  => #t)
      (check (shortlist-prewarm-mode-tag-required? #t 256)  => #t)
      (check (shortlist-prewarm-mode-tag-required? #t 1088) => #t)
      (check (shortlist-prewarm-mode-tag-required? #f 256)  => #f)
      (check (shortlist-prewarm-mode-tag-required? #f 1088) => #f))

    (test-case "Section 4: Prompt prefill enforces ZeroUlpExact while pruner body preserves rank"
      (check (inram-prefill-effective-cert-rank #f 180 180 0) => 2)
      (check (inram-prefill-effective-cert-rank #f 180 180 1) => 2)
      (check (inram-prefill-effective-cert-rank #f 180 180 2) => 2)
      (check (inram-prefill-effective-cert-rank #f 179 180 0) => 0)
      (check (inram-prefill-effective-cert-rank #f 179 180 1) => 1)
      (check (inram-prefill-effective-cert-rank #t 180 180 0) => 0)
      (check (inram-prefill-effective-cert-rank #t 180 180 1) => 1))))
