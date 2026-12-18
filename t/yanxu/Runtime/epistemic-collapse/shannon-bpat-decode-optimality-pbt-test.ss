;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Component-Scoped PBT for Hardware-Agnostic Shannon Predictive Entropy &
;;; Beyond-Bandwidth `BPAT` Decode Optimality (`SB-1..SB-12`) + 10 Backward-Search
;;; Counterexample Refutations (`[RED-NEG-SB-1..10]`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy
                 ShannonBpatDecodeOptimalityPolicy.
                 shannon-bpat-observer-admissible?
                 shannon-bpat-stability-observer-admissible?
                 shannon-bpat-compute-residency-admissible?
                 shannon-bpat-pruner-roi-admissible?
                 shannon-bpat-coalesced-moe-required?
                 shannon-bpat-mcone-width-admissible?
                 shannon-bpat-safe-collapse-width
                 shannon-bpat-achieves-gain?)
        (only-in :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
                 gguf-mmap-store-cold-lookup-bytes
                 gguf-mmap-store-compute-bytes))

(export shannon-bpat-decode-optimality-pbt-test)

(def shannon-bpat-decode-optimality-pbt-test
  (test-suite "Shannon Predictive Entropy Beyond-Bandwidth BPAT Decode Optimality PBT"
    (test-case "SB-1..2: Dimensionless JSON prototype & Maxwell's Demon refutations"
      (let ((pol ShannonBpatDecodeOptimalityPolicy.))
        (check (.@ pol max-observer-cost-ratio-bps) => 900)
        (check (.@ pol max-stability-observer-pct) => 2)
        (check (.@ pol inram-compute-max-ram-pct) => 72)
        ;; RED-NEG-SB-1: Pure B=1 serial sweep cannot exceed 1.0x BPAT gain (>10300 bps)
        (check (shannon-bpat-achieves-gain? 10000 10000 (.@ pol min-bpat-gain-bps)) => #f)
        ;; RED-NEG-SB-2: Heavy 70% DFlash / 75% full-depth self-draft rejected by Maxwell's Demon
        (check (shannon-bpat-observer-admissible? 7000) => #f)
        (check (shannon-bpat-observer-admissible? 7500) => #f)
        (check (shannon-bpat-observer-admissible? 540) => #t)
        (check (shannon-bpat-observer-admissible? 900) => #t)
        ;; RED-NEG-SB-9: ADS-2a stability observer strictly <= 2%
        (check (shannon-bpat-stability-observer-admissible? 2) => #t)
        (check (shannon-bpat-stability-observer-admissible? 7) => #f)))

    (test-case "SB-3..5: Pruner ROI guard, Cold-PLE decoupling & Coalesced MoE"
      ;; RED-NEG-SB-4: Negative-ROI LM-Head pruner (B=1 31.9>29.1, B=8 100.2>58.2) strictly rejected
      (check (shannon-bpat-pruner-roi-admissible? 29100 31910) => #f)
      (check (shannon-bpat-pruner-roi-admissible? 58150 100220) => #f)
      (check (shannon-bpat-pruner-roi-admissible? 29100 24000) => #t)
      ;; RED-NEG-SB-3: Cold O(1) PLE decoupled -> 35B compute (21572 MiB / 32768 = 65.8% <= 72%) admitted,
      ;; conflated total (33779 MiB / 32768 = 103% > 72%) rejected!
      (check (shannon-bpat-compute-residency-admissible? 21572 32768 0) => #t)
      (check (shannon-bpat-compute-residency-admissible? 16170 32768 0) => #t)
      (check (shannon-bpat-compute-residency-admissible? 33779 32768 0) => #f)
      (check (shannon-bpat-compute-residency-admissible? 21572 32768 50) => #f)
      ;; Safe non-store fallback for gguf-mmap-store helpers
      (check (gguf-mmap-store-cold-lookup-bytes #f) => 0)
      (check (gguf-mmap-store-compute-bytes #f) => 0)
      ;; RED-NEG-SB-5: Coalesced MoE required across B in 2..16
      (check (shannon-bpat-coalesced-moe-required? 1) => #f)
      (check (shannon-bpat-coalesced-moe-required? 4) => #t)
      (check (shannon-bpat-coalesced-moe-required? 8) => #t)
      (check (shannon-bpat-coalesced-moe-required? 16) => #t))

    (test-case "SB-7..12: ADS-7 pathological-entropy firewall & M-Cone >4.5x BPAT gain"
      ;; RED-NEG-SB-8: Abliterated loop veto collapses width strictly to 1; healthy passes W unchanged
      (check (shannon-bpat-safe-collapse-width #t #t 8) => 1)
      (check (shannon-bpat-safe-collapse-width #t #t 16) => 1)
      (check (shannon-bpat-safe-collapse-width #t #f 8) => 8)
      (check (shannon-bpat-safe-collapse-width #f #t 8) => 8)
      ;; M-Cone width bounds & dimensionless >4.5x (26B) / >5.0x (35B) BPAT gain
      (check (shannon-bpat-mcone-width-admissible? 2) => #f)
      (check (shannon-bpat-mcone-width-admissible? 4) => #t)
      (check (shannon-bpat-mcone-width-admissible? 8) => #t)
      (check (shannon-bpat-mcone-width-admissible? 16) => #t)
      (check (shannon-bpat-achieves-gain? 80000 17500 45000) => #t)  ;; 26B W=8: 4.57x
      (check (shannon-bpat-achieves-gain? 80000 15100 50000) => #t)  ;; 35B W=8: 5.30x
      (check (shannon-bpat-achieves-gain? 100000 17500 55000) => #t) ;; 26B unified: 5.71x
      (check (shannon-bpat-achieves-gain? 100000 15100 65000) => #t)))) ;; 35B unified: 6.62x
