;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Handoff Critical-Path Decoupling and Closed-Set
;;; Shortlist Shannon Entropy Projection (`HandoffShortlistSpineAndLookaheadLaw.lean`).

(import :std/test
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence SlabConvergencePolicy.)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 overram-piggyback-lookahead-cap two-hop-corouter-lookahead-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-residency-handoff overram-handoff-swap-admissible?)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 create-suffix-window-drafter suffix-drafter-seed-tokens! mtp-suffix-tip-extend-count suffix-drafter-extend-linear-tip!))

(export handoff-shortlist-spine-and-lookahead-pbt-test)

(def handoff-shortlist-spine-and-lookahead-pbt-test
  (test-suite "Handoff decoupling and shortlist Shannon stratum PBTs"
    (test-case "Over-RAM closed-set shortlist suppresses destructive handoff swaps"
      (for-each
        (lambda (sl)
          (for-each
            (lambda (hits)
              (check (overram-handoff-swap-admissible? #t sl 76 76 1784 hits 2) => #f)
              (check (overram-handoff-swap-admissible? #t sl 40 76 328 hits 2) => #f))
            '(2 3 4 12 64)))
        '(1 2 32 48 1024)))

    (test-case "Over-RAM full pool suppresses short-prompt noise (< 512 phv or < 4 hits) and preserves long-prompt shifts"
      ;; 32-tok & 41-tok prompts (`tot-phv = 256, 328 < 512`) rejected even with hits >= 4
      (check (overram-handoff-swap-admissible? #t 0 81 81 256 6 2) => #f)
      (check (overram-handoff-swap-admissible? #t 0 81 81 328 5 2) => #f)
      ;; Long prompt (`tot-phv >= 512`) rejects hits < 4, admits hits >= 4
      (check (overram-handoff-swap-admissible? #t 0 81 81 1784 3 2) => #f)
      (check (overram-handoff-swap-admissible? #t 0 81 81 1784 4 2) => #t)
      (check (overram-handoff-swap-admissible? #t 0 81 81 1784 12 2) => #t)
      ;; In-RAM remains unaffected
      (check (overram-handoff-swap-admissible? #f 32 81 81 256 2 2) => #t)
      (check (overram-handoff-swap-admissible? #f 0 81 81 256 2 2) => #t))

    (test-case "Closed-set shortlist Shannon projection bounds BoundedKl (<= 1024 stride) to ultra-calm and keeps exact/argmax/FR-Spec immune"
      ;; BoundedKl closed-set enum (16-stride padded `32..1024`) projects stale active/calm entropy to 0 (ultra-calm)
      (for-each
        (lambda (sl)
          (for-each
            (lambda (stale-h)
              (let ((eff (.call SlabConvergencePolicy. effective-shortlist-entropy-mbits 45430 sl stale-h)))
                (check eff => 0)
                (check (.call SlabConvergencePolicy. entropy-stratum 45430 #t eff) => 'ultra-calm)
                (check (.call SlabConvergencePolicy. admit-root-floor-q16 45430 #t eff) => 32768)
                (check (.call SlabConvergencePolicy. admit-root-k-min 8 45430 #t eff) => 2)))
            '(-1 1200 2500)))
        '(1 2 32 48 64 1024))
      ;; Wide FR-Spec shortlist (> 1024) and open vocab (0) are never projected
      (check (.call RateDistortionContractMixin. effective-shortlist-entropy-mbits 45430 0 1400) => 1400)
      (check (.call RateDistortionContractMixin. effective-shortlist-entropy-mbits 45430 4096 1400) => 1400)
      ;; ZeroUlpExact and ArgmaxInvariant strictly immune
      (check (.call RateDistortionContractMixin. effective-shortlist-entropy-mbits 65536 32 -1) => -1)
      (check (.call RateDistortionContractMixin. effective-shortlist-entropy-mbits 52429 48 1400) => 1400))

    (test-case "Zero-GPU suffix-tip linear spine extension obeys cap, >=3 match guard, and linear parent chain"
      ;; Pure count law
      (check (mtp-suffix-tip-extend-count 3 4 3 5 6 8) => 3)
      (check (mtp-suffix-tip-extend-count 3 2 3 5 6 8) => 0)
      (check (mtp-suffix-tip-extend-count 3 2 1 5 6 8) => 0)
      (check (mtp-suffix-tip-extend-count 1 5 3 5 6 8) => 0)
      (check (mtp-suffix-tip-extend-count 6 5 3 5 6 8) => 0)
      ;; Live suffix-window-drafter tip extension test
      (let* ((drv   (create-suffix-window-drafter 128))
             (ring  '#s32(10 20))
             (vtoks (make-s32vector 8 0))
             (vpars (make-s32vector 8 -1)))
        (suffix-drafter-seed-tokens! drv '#s32(10 20 30 40 50 60 70 80 90))
        ;; MTP drafted 30 -> 40 -> 50 (`cur-n = 3`), preceded by ring `(10 20)` -> exact 5-tok match -> extends to 60,70,80 (`B = 6`)
        (s32vector-set! vtoks 0 30) (s32vector-set! vpars 0 -1)
        (s32vector-set! vtoks 1 40) (s32vector-set! vpars 1 0)
        (s32vector-set! vtoks 2 50) (s32vector-set! vpars 2 1)
        (let ((n2 (suffix-drafter-extend-linear-tip! drv ring 2 vtoks vpars 3 6 8 3)))
          (check n2 => 6)
          (check (s32vector-ref vtoks 3) => 60)
          (check (s32vector-ref vpars 3) => 2)
          (check (s32vector-ref vtoks 4) => 70)
          (check (s32vector-ref vpars 4) => 3)
          (check (s32vector-ref vtoks 5) => 80)
          (check (s32vector-ref vpars 5) => 4))
        ;; Noisy 2-token match (`99 40 50`) must NOT extend (mlen = 2 < 3)
        (s32vector-set! vtoks 0 99) (s32vector-set! vtoks 1 40) (s32vector-set! vtoks 2 50)
        (check (suffix-drafter-extend-linear-tip! drv '#s32(88 77) 2 vtoks vpars 3 6 8 3) => 3)))

    (test-case "h_40-exact 2-hop corouter piggyback lookahead bounds batch <= 6 and rejects hop >= 3 or low confidence"
      (check (overram-piggyback-lookahead-cap 0) => 0)
      (check (overram-piggyback-lookahead-cap 1) => 3)
      (check (overram-piggyback-lookahead-cap 2) => 3)
      (check (overram-piggyback-lookahead-cap 3) => 2)
      (check (overram-piggyback-lookahead-cap 4) => 2)
      (check (overram-piggyback-lookahead-cap 5) => 0)
      ;; Hop 1 and Hop 2 admitted within cap and min-freq >= 2
      (check (two-hop-corouter-lookahead-admissible? #t #f #f 5 6 40 1 0 3 2 2) => #t)
      (check (two-hop-corouter-lookahead-admissible? #t #f #f 5 7 40 1 2 3 3 2) => #t)
      ;; Hop 3, resident duplicates, low confidence (< 2), heavy bursts (> 4), or cap overflow rejected
      (check (two-hop-corouter-lookahead-admissible? #t #f #f 5 8 40 1 0 3 5 2) => #f)
      (check (two-hop-corouter-lookahead-admissible? #t #t #f 5 6 40 1 0 3 5 2) => #f)
      (check (two-hop-corouter-lookahead-admissible? #t #f #t 5 6 40 1 0 3 5 2) => #f)
      (check (two-hop-corouter-lookahead-admissible? #t #f #f 5 6 40 1 0 3 1 1) => #f)
      (check (two-hop-corouter-lookahead-admissible? #t #f #f 5 6 40 5 0 3 5 2) => #f)
      (check (two-hop-corouter-lookahead-admissible? #t #f #f 5 6 40 1 3 3 5 2) => #f))))
