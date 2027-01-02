;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Canonical Compacted Subtag Normalization, Split-K
;;; Prewarm Deduplication, Single-Pass Pre-DFlash Fast-Warm, Idle-Warn In-RAM
;;; Background Advise, & Shannon Geometric Horizon Tail Gain
;;; (`OoppSubtagPrewarmDedupMadviseAndHorizonTailLaw.lean`).

(import :std/test
        (only-in :tao3k/kontinuum/std/decoding/objects
                 mimo-flash-effective-subtag
                 inram-prewarm-compacted-positions
                 inram-prewarm-decode-positions
                 inram-shortlist-prewarm-positions
                 silence-warm-pre-dflash-fast-warm?
                 inram-bg-advise-layer-admissible?
                 dflash-horizon-tail-gain-milli
                 tile-cliff-verify-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-flash-rewriter
                 mimo-flash-select-splits))

(export oopp-subtag-prewarm-dedup-madvise-and-horizon-tail-pbt-test)

(def oopp-subtag-prewarm-dedup-madvise-and-horizon-tail-pbt-test
  (test-suite "Canonical Compacted Subtag, Split-K Dedup, Idle-Warn Advise & Horizon Tail Gain PBT"

    (test-case "Compacted subtag normalizes to canonical 0 and restores cleanly on uncompact"
      (for-each
        (lambda (p)
          (check (mimo-flash-effective-subtag #t p) => 0)
          (check (fx>= (mimo-flash-effective-subtag #f p) 1) => #t)
          (when (fx>= p 1)
            (check (mimo-flash-effective-subtag #f p) => p))
          (check (not (fx= (mimo-flash-effective-subtag #t p)
                           (mimo-flash-effective-subtag #f p))) => #t))
        '(0 1 2 4 8 16))
      (check (inram-prewarm-compacted-positions) => '(0)))

    (test-case "Non-Super32 decode/shortlist positions elide redundant pos=256 while preserving all Split-K regimes"
      (for-each
        (lambda (B)
          (check (mimo-flash-select-splits (fx+ 0 B) 2 8 B 8 16)
                 => (mimo-flash-select-splits (fx+ 256 B) 2 8 B 8 16)))
        '(1 2 3 4 5 6 7 8 12 16))
      (check (inram-prewarm-decode-positions #f #f) => '(0 400 520 1088))
      (check (inram-prewarm-decode-positions #t #f) => '(0 256 400 520 1088))
      (check (inram-prewarm-decode-positions #f #t) => '(0))
      (check (inram-prewarm-decode-positions #t #t) => '(0 256))
      (check (inram-shortlist-prewarm-positions #f) => '(0 400 520 1088 2048))
      (check (inram-shortlist-prewarm-positions #t) => '(0 256 400 520 1088 2048)))

    (test-case "Single-pass pre-DFlash fast-warm prevents duplicate full prewarm compile"
      (check (silence-warm-pre-dflash-fast-warm? #t #f) => #t)
      (check (silence-warm-pre-dflash-fast-warm? #t #t) => #f)
      (check (silence-warm-pre-dflash-fast-warm? #f #f) => #f)
      (check (silence-warm-pre-dflash-fast-warm? #f #t) => #f))

    (test-case "In-RAM background MADV_WILLNEED admits idle warn (pressure<=1, swapout=0) and fails closed on critical/swapout/turn/yield/overram"
      (check (inram-bg-advise-layer-admissible? #t #f 0 0 0) => #t)
      (check (inram-bg-advise-layer-admissible? #t #f 0 1 0) => #t)
      (check (inram-bg-advise-layer-admissible? #t #f 0 2 0) => #f)
      (check (inram-bg-advise-layer-admissible? #t #f 0 0 1) => #f)
      (check (inram-bg-advise-layer-admissible? #t #f 0 1 1) => #f)
      (check (inram-bg-advise-layer-admissible? #t #f 1 0 0) => #f)
      (check (inram-bg-advise-layer-admissible? #t #t 0 0 0) => #f)
      (check (inram-bg-advise-layer-admissible? #f #f 0 0 0) => #f))

    (test-case "Parameter-free Shannon geometric horizon tail gain is monotone, bounded, and Pareto-exact at B=8->16 cliff"
      (check (dflash-horizon-tail-gain-milli 0) => 0)
      (check (dflash-horizon-tail-gain-milli 499) => 0)
      (let ((prev 0))
        (do ((p 500 (fx+ p 20))) ((fx> p 1000))
          (let ((g (dflash-horizon-tail-gain-milli p)))
            (check (fx>= g prev) => #t)
            (check (fx<= g 8000) => #t)
            (set! prev g))))
      ;; Measured M2 Pro ratio: tau8=1860, tau16=2660 (1.43x)
      ;; Moderate acceptance (p=0.75, 0.85) stays at B=8; high acceptance (p=0.92, 0.95) unlocks B=16!
      (check (tile-cliff-verify-cap 16 3600 (dflash-horizon-tail-gain-milli 750) 1860 2660) => 8)
      (check (tile-cliff-verify-cap 16 4850 (dflash-horizon-tail-gain-milli 850) 1860 2660) => 8)
      (check (tile-cliff-verify-cap 16 6090 (dflash-horizon-tail-gain-milli 920) 1860 2660) => 16)
      (check (tile-cliff-verify-cap 16 6730 (dflash-horizon-tail-gain-milli 950) 1860 2660) => 16))))
