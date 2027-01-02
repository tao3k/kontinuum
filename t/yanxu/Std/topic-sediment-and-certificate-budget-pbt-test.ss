;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT for Engineering Rules & POO Policies `ND-13a..13d`: Cross-Session Signed
;;; Topic-Cluster Sediment & Temporal-Decay Evolution, Certificate-Stratified
;;; POO Residency Budgets & Triple-Accelerator Parity, and Bounded Zero-Eviction
;;; Markov Next-Topic `MADV_WILLNEED` Prefetch.

(import :std/test
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget)

(export topic-sediment-and-certificate-budget-pbt-test)

(def topic-sediment-and-certificate-budget-pbt-test
  (test-suite "ND-13a..13d Topic Sediment Decay, Cert Budgets, Tri-Accel & Markov PBT"

    (test-case "ND-13a signed topic-sediment load fences (RED-NEG-ND13-1 & RED-NEG-ND13-2)"
      (check (nd13-topic-sediment-load-admissible? 1 9999 9999 30 30 128 128 10 10 1 1 1 1) => #t)
      ;; RED-NEG-ND13-1: cross-tenant rejected
      (check (nd13-topic-sediment-load-admissible? 1 9999 9999 30 30 128 128 10 20 1 1 1 1) => #f)
      ;; RED-NEG-ND13-2: bad model digest or zero digest rejected
      (check (nd13-topic-sediment-load-admissible? 1 1111 2222 30 30 128 128 10 10 1 1 1 1) => #f)
      (check (nd13-topic-sediment-load-admissible? 1 0 0 30 30 128 128 10 10 1 1 1 1) => #f)
      ;; Schema, topology, slot, and epoch mismatches rejected
      (check (nd13-topic-sediment-load-admissible? 2 9999 9999 30 30 128 128 10 10 1 1 1 1) => #f)
      (check (nd13-topic-sediment-load-admissible? 1 9999 9999 28 30 128 128 10 10 1 1 1 1) => #f)
      (check (nd13-topic-sediment-load-admissible? 1 9999 9999 30 30 64 128 10 10 1 1 1 1) => #f)
      (check (nd13-topic-sediment-load-admissible? 1 9999 9999 30 30 128 128 10 10 1 2 1 1) => #f)
      (check (nd13-topic-sediment-load-admissible? 1 9999 9999 30 30 128 128 10 10 1 1 1 2) => #f))

    (test-case "ND-13a temporal decay monotonicity, expiry & bounded capacity (RED-NEG-ND13-3 & 4)"
      (check (nd13-decayed-score 4000 0 32 256) => 4000)
      (check (nd13-decayed-score 4000 32 32 256) => 2000)
      (check (nd13-decayed-score 4000 64 32 256) => 1000)
      ;; Monotone non-increasing across sampled ages
      (let lp ((a 0) (prev 4000))
        (when (<= a 270)
          (let ((cur (nd13-decayed-score 4000 a 32 256)))
            (check (<= cur prev) => #t)
            (check (<= cur 4000) => #t)
            (lp (+ a 1) cur))))
      ;; RED-NEG-ND13-3: age > maxAge zeros score and expires entry
      (check (nd13-decayed-score 4000 257 32 256) => 0)
      (check (nd13-topic-entry-expired? 300 43 256 0 1) => #t)
      ;; Clock skew fails closed as expired
      (check (nd13-topic-entry-expired? 10 15 256 100 1) => #t)
      ;; Healthy fresh entry is not expired
      (check (nd13-topic-entry-expired? 50 40 256 120 1) => #f)
      ;; RED-NEG-ND13-4: overflow triggers mandatory eviction
      (check (nd13-topic-registry-evict-needed? 64 +nd13-default-max-topic-entries+) => #f)
      (check (nd13-topic-registry-evict-needed? 65 +nd13-default-max-topic-entries+) => #t))

    (test-case "ND-13b certificate-stratified POO budgets, floor protection & tri-parity (RED-NEG-ND13-5 & 6)"
      (let ((b0 (nd13-resolve-cert-residency-budget TopicSedimentPolicy. 0 0))
            (b1 (nd13-resolve-cert-residency-budget TopicSedimentPolicy. 0 1))
            (b2 (nd13-resolve-cert-residency-budget TopicSedimentPolicy. 0 2))
            ;; RED-NEG-ND13-5: caller-pinned ZeroUlp (2) never weakened by govRank 0
            (bf (nd13-resolve-cert-residency-budget TopicSedimentPolicy. 2 0))
            ;; Self-mix safety: passing mixin itself must NOT crash C4 linearization!
            (bs (nd13-resolve-cert-residency-budget ZeroUlpResidencyMixin. 2 2)))
        (check (nd13-cert-residency-budget-eff-rank b0) => 0)
        (check (nd13-cert-residency-budget-b1-prune-allowed? b0) => #t)
        (check (nd13-cert-residency-budget-res-mass-floor-q16 b0) => +nd13-bounded-kl-floor-q16+)
        (check (nd13-cert-residency-budget-eff-rank b1) => 1)
        (check (nd13-cert-residency-budget-b1-prune-allowed? b1) => #f)
        (check (nd13-cert-residency-budget-res-mass-floor-q16 b1) => +nd13-argmax-floor-q16+)
        (check (nd13-cert-residency-budget-eff-rank b2) => 2)
        (check (nd13-cert-residency-budget-b1-prune-allowed? b2) => #f)
        (check (nd13-cert-residency-budget-res-mass-floor-q16 b2) => +nd13-zero-ulp-floor-q16+)
        ;; Monotonicity across tiers
        (check (<= +nd13-min-res-floor-q16+ (nd13-cert-residency-budget-res-mass-floor-q16 b0)) => #t)
        (check (<= (nd13-cert-residency-budget-res-mass-floor-q16 b0)
                   (nd13-cert-residency-budget-res-mass-floor-q16 b1)) => #t)
        (check (<= (nd13-cert-residency-budget-res-mass-floor-q16 b1)
                   (nd13-cert-residency-budget-res-mass-floor-q16 b2)) => #t)
        (check (<= (nd13-cert-residency-budget-prefetch-k b0)
                   (nd13-cert-residency-budget-prefetch-k b1)) => #t)
        (check (<= (nd13-cert-residency-budget-prefetch-k b1)
                   (nd13-cert-residency-budget-prefetch-k b2)) => #t)
        (check (>= (nd13-cert-residency-budget-promote-hyst b0)
                   (nd13-cert-residency-budget-promote-hyst b2)) => #t)
        ;; Immutable caller floor & self-mix safety
        (check (nd13-cert-residency-budget-eff-rank bf) => 2)
        (check (nd13-cert-residency-budget-b1-prune-allowed? bf) => #f)
        (check (nd13-cert-residency-budget-res-mass-floor-q16 bf) => 65536)
        (check (nd13-cert-residency-budget-eff-rank bs) => 2))
      ;; RED-NEG-ND13-6: triple-accelerator parity check
      (check (nd13-tri-accel-parity? 0 0 0 0 #t #t #t) => #t)
      (check (nd13-tri-accel-parity? 0 0 0 2 #t #t #t) => #f)
      (check (nd13-tri-accel-parity? 1 1 2 1 #t #t #t) => #f)
      (check (nd13-tri-accel-parity? 1 1 2 1 #t #f #t) => #t))

    (test-case "ND-13c Markov prefetch guard & policy self-mix safety (RED-NEG-ND13-7 & 8)"
      (check (nd13-markov-prefetch-admissible? 101 202 2 1 120 4 30 #t #t #t #f) => #t)
      ;; RED-NEG-ND13-7: cross-tenant or expired target rejected
      (check (nd13-markov-prefetch-admissible? 101 202 3 1 60 4 30 #f #t #t #f) => #f)
      (check (nd13-markov-prefetch-admissible? 101 202 3 1 60 4 30 #t #t #t #t) => #f)
      ;; Self-loop topic rejected
      (check (nd13-markov-prefetch-admissible? 101 101 3 1 60 4 30 #t #t #t #f) => #f)
      ;; RED-NEG-ND13-8: slice overflow rejected (`241 > 2 * 30 * 4`)
      (check (nd13-markov-prefetch-admissible? 101 202 3 1 241 4 30 #t #t #t #f) => #f)
      ;; POO self-mix + custom override safety
      (let* ((c0 (nd13-resolve-sediment-config TopicSedimentPolicy.))
             (c1 (nd13-resolve-sediment-config (.o max-topic-entries: 16 markov-max-prefetch-per-layer: 2))))
        (check (nd13-sediment-config-max-topic-entries c0) => 64)
        (check (nd13-sediment-config-max-topic-entries c1) => 16)
        (check (nd13-sediment-config-markov-max-prefetch-per-layer c1) => 2)))))
