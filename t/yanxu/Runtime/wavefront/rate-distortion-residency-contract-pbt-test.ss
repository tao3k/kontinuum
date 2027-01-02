;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Stage A Base POO Rate-Distortion Contract & Split-Ind OOPP Cache:
;;;   - Verifies `RateDistortionContractMixin.` (`std/contracts/rate-distortion.ss`)
;;;     composed cleanly into `SlabConvergencePolicy.` with zero per-namespace prefix spam.
;;;   - Verifies OOPP full-model superblock caching & cold-compile ROI isolation.

(import :std/test
        (only-in :clan/poo/object .call .mix .o)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 overram-wave-roi-cold?))

(export rate-distortion-residency-contract-pbt-test)

(def rate-distortion-residency-contract-pbt-test
  (test-suite "Stage A Base POO Rate-Distortion Contract & Split-Ind OOPP Cache PBT"
    (test-case "Base RateDistortionContractMixin. enforces ZeroUlpExact & ArgmaxInvariant immunity"
      (check (rate-distortion-contract-valid? RateDistortionContractMixin.) => #t)
      (check (rate-distortion-contract-valid? SlabConvergencePolicy.) => #t)
      (for-each
        (lambda (hm)
          (check (.call SlabConvergencePolicy. entropy-stratum 65536 #t hm) => 'zero-ulp-exact)
          (check (.call SlabConvergencePolicy. admit-root-floor-q16 65536 #t hm) => 65536)
          (check (.call SlabConvergencePolicy. admit-spec-floor-q16 65536 #t hm) => 65536)
          (check (.call SlabConvergencePolicy. admit-root-k-min 8 65536 #t hm) => 8)
          (check (.call SlabConvergencePolicy. entropy-stratum 52429 #t hm) => 'argmax-invariant)
          (check (.call SlabConvergencePolicy. admit-root-floor-q16 52429 #t hm) => 52429))
        '(0 200 600 1200 1800 3500)))

    (test-case "Base POO mixin enforces <=3 discrete BoundedKl strata, k_min>=2, keep-floor>=39322, and slot override"
      (let ((seen (make-hash-table)))
        (do ((hm 0 (fx+ hm 137))) ((fx> hm 5000))
          (let ((fl (.call SlabConvergencePolicy. admit-root-floor-q16 39322 #t hm))
                (km (.call SlabConvergencePolicy. admit-root-k-min 8 39322 #t hm)))
            (hash-put! seen fl #t)
            (check (fx>= km 2) => #t)
            (check (fx>= (.call SlabConvergencePolicy. keep-floor-q16 fl) 39322) => #t)))
        (check (fx<= (hash-length seen) 3) => #t))
      (check (.call SlabConvergencePolicy. admit-root-floor-q16 39322 #t 400) => 32768)
      (check (.call SlabConvergencePolicy. admit-spec-floor-q16 39322 #t 400) => 16384)
      (check (.call SlabConvergencePolicy. admit-spec-floor-q16 39322 #t 2200) => 26214)
      (check (.call SlabConvergencePolicy. admit-root-k-min 8 39322 #t 400) => 2)
      (check (.call SlabConvergencePolicy. admit-root-floor-q16 39322 #t 1200) => 36045)
      (check (.call SlabConvergencePolicy. admit-root-floor-q16 39322 #t 2200) => 39322)
      (check (.call SlabConvergencePolicy. admit-root-floor-q16 39322 #f 400) => 39322)
      (check (.call SlabConvergencePolicy. admit-root-k-min 8 39322 #t 2200) => 3)
      ;; Stage C Multi-Source Wavefront Collapse contract (`C1`..`C3`) directly on base POO mixin
      (check (.call RateDistortionContractMixin. wavefront-verify-width-cap #t #t #f 120 8) => 8)
      (check (.call RateDistortionContractMixin. wavefront-verify-width-cap #t #f #f 120 8) => 2)
      (check (.call RateDistortionContractMixin. wavefront-verify-width-cap #f #t #t 120 16) => 16)
      (check (.call RateDistortionContractMixin. wavefront-spine-tail-extend-count 3 5 8) => 5)
      (check (.call RateDistortionContractMixin. wavefront-spine-tail-extend-count 3 8 8) => 5)
      (check (.call RateDistortionContractMixin. wavefront-aux-graft-budget 6 8) => 2)
      ;; POO mixin specialization overrides slot cleanly while inheriting contract validation
      (let ((custom (.mix (.o ultra-calm-root-floor-q16: 18000) RateDistortionContractMixin.)))
        (check (rate-distortion-contract-valid? custom) => #t)
        (check (.call custom admit-root-floor-q16 39322 #t 400) => 18000)))

    (test-case "OOPP Split-Ind caches full-model superblocks and fails closed on partial Mode-B"
      (check (split-ind-oopp-sb-cache-admissible? #t 0 39 40 0) => #t)
      (check (.call SlabConvergencePolicy. .oopp-sb-cache-admissible? #t 0 39 40 16) => #t)
      (check (split-ind-oopp-sb-cache-admissible? #t 0  9 40 0) => #f)
      (check (split-ind-oopp-sb-cache-admissible? #t 10 39 40 0) => #f)
      (check (split-ind-oopp-sb-cache-admissible? #f 0  9 40 0) => #t)
      (check (split-ind-oopp-sb-cache-admissible? #f 0 39 40 17) => #f))

    (test-case "Cold-compile ROI isolation exempts genuine one-time compiles while charging warm waves"
      (let ((obs1 (split-ind-batch-cold-compile-observed? 2 #t #t 10 10))
            (obs2 (.call SlabConvergencePolicy. .batch-cold-compile-observed? 2 #t #f 10 50))
            (obs3 (split-ind-batch-cold-compile-observed? 2 #t #f 50 50)))
        (check obs1 => #t)
        (check (overram-wave-roi-cold? #t #t #t obs1 #f) => #t)
        (check obs2 => #t)
        (check (overram-wave-roi-cold? #t #t #t obs2 #f) => #t)
        (check obs3 => #f)
        (check (overram-wave-roi-cold? #f #t #t obs3 #f) => #f)
        (check (overram-wave-roi-cold? #t #t #t obs3 #f) => #f)))))
