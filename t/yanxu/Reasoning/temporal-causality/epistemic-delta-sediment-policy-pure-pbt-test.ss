;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Algebraic Property-Based Tests for Constitutional Law 18:
;;; `reasoning/temporal-causality/epistemic-delta-sediment-policy.ss`.

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-delta-sediment-policy)

(export epistemic-delta-sediment-policy-pure-pbt-test)

(def epistemic-delta-sediment-policy-pure-pbt-test
  (test-suite "Constitutional Law 18 Epistemic Delta Sediment Policy Pure PBT"
    (test-case "DC-1a..1b: O(|Delta|) commit admits zero historical rewrite and rejects violations"
      (let ((ok (delta-chain-evaluate-commit
                  DeltaSedimentChainPolicy.
                  1200 2500000 3 1024 0 #t #t #t #t #t 0 1)))
        (check (delta-chunk-commit-verdict-admitted? ok) => #t)
        (check (delta-chunk-commit-verdict-reason ok) => 'delta-chunk-commit-admitted)
        (check (fl> (delta-chunk-commit-verdict-write-amplification-ratio ok) 0.0) => #t)
        (check (fl< (delta-chunk-commit-verdict-write-amplification-ratio ok) 0.01) => #t))
      ;; Zero full bytes edge case
      (let ((z (delta-chain-check-commit 0 0 1 0 0 #t #t #t #t #t 0 1)))
        (check (delta-chunk-commit-verdict-admitted? z) => #t)
        (check (delta-chunk-commit-verdict-write-amplification-ratio z) => 0.0))
      ;; Reject historical rewrite, broken parent CID, mutated base CID, bad sha256,
      ;; symlink, cross-tenant, non-monotonic chain depth, and empty delta
      (check (delta-chunk-commit-verdict-reason
               (delta-chain-check-commit 100 10000 2 100 512 #t #t #t #t #t 0 1))
             => 'historical-base-chunk-rewritten)
      (check (delta-chunk-commit-verdict-reason
               (delta-chain-check-commit 100 10000 2 100 0 #f #t #t #t #t 0 1))
             => 'broken-parent-cid-link)
      (check (delta-chunk-commit-verdict-reason
               (delta-chain-check-commit 100 10000 2 100 0 #t #f #t #t #t 0 1))
             => 'base-cid-mutated)
      (check (delta-chunk-commit-verdict-reason
               (delta-chain-check-commit 100 10000 2 100 0 #t #t #f #t #t 0 1))
             => 'delta-child-sha256-failed)
      (check (delta-chunk-commit-verdict-reason
               (delta-chain-check-commit 100 10000 2 100 0 #t #t #t #f #t 0 1))
             => 'symlink-or-non-regular-file)
      (check (delta-chunk-commit-verdict-reason
               (delta-chain-check-commit 100 10000 2 100 0 #t #t #t #t #f 0 1))
             => 'cross-tenant-domain-mismatch)
      (check (delta-chunk-commit-verdict-reason
               (delta-chain-check-commit 100 10000 2 100 0 #t #t #t #t #t 0 3))
             => 'non-monotonic-chain-depth)
      (check (delta-chunk-commit-verdict-reason
               (delta-chain-check-commit 100 10000 0 100 0 #t #t #t #t #t 0 1))
             => 'empty-delta-chunk))

    (test-case "DC-1c: Multi-chunk selective cold hydration enforces zero manifest read & zero zombies"
      (let ((ok (delta-chain-evaluate-hydration
                  DeltaSedimentChainPolicy.
                  1200 4 2500000 1200 0 #t 5 1000 1 0 0 6)))
        (check (multi-chunk-hydration-verdict-admitted? ok) => #t)
        (check (multi-chunk-hydration-verdict-reason ok) => 'multi-chunk-selective-admitted)
        (check (fl> (multi-chunk-hydration-verdict-cold-skip-pct ok) 99.0) => #t))
      (check (multi-chunk-hydration-verdict-reason
               (delta-chain-check-hydration 100 4 10000 400 1 #t 2 200 0 0 0 2))
             => 'full-manifest-read-forbidden)
      (check (multi-chunk-hydration-verdict-reason
               (delta-chain-check-hydration 100 4 10000 400 0 #f 2 200 0 0 0 2))
             => 'broken-delta-chain-link)
      (check (multi-chunk-hydration-verdict-reason
               (delta-chain-check-hydration 100 4 10000 400 0 #t 2 200 0 1 0 2))
             => 'cross-chunk-zombie-in-cut)
      (check (multi-chunk-hydration-verdict-reason
               (delta-chain-check-hydration 100 4 10000 400 0 #t 2 200 0 0 8 2))
             => 'summary-loss-forbidden)
      (check (multi-chunk-hydration-verdict-reason
               (delta-chain-check-hydration 10 2 1000 200 0 #t 13 200 0 0 0 13))
             => 'cut-exceeds-total-vertices)
      (check (multi-chunk-hydration-verdict-reason
               (delta-chain-check-hydration 10 2 1000 200 0 #t 4 1300 0 0 0 4))
             => 'cut-exceeds-total-cold-bytes)
      (check (multi-chunk-hydration-verdict-reason
               (delta-chain-check-hydration 10 2 1000 200 0 #t 4 200 0 0 0 3))
             => 'drafter-under-seeded))

    (test-case "IW-2a..2c: Inter-wave hologram ranking, capacity bounds, tenant fence & few-global floor"
      ;; Frequency-ranked deterministic per-layer top-K with preloaded anchor boost + negative filter
      (let ((ranked (interwave-rank-hologram-coords
                      '((0 . 7) (0 . 7) (0 . 3) (0 . 9) (-1 . 2) (1 . 4) (1 . 1) (2 . 5))
                      '((0 . 3))
                      max-per-layer: 2
                      plane0-budget: 3)))
        (check (length ranked) => 3)
        ;; Layer 0: (0 . 3) and (0 . 7) both freq 2 -> tie-break expert 3 < 7; layer 1: (1 . 1) < (1 . 4)
        (check ranked => '((0 . 3) (0 . 7) (1 . 1))))
      ;; Admitted transfer plan via CLOS-MOP generic
      (let ((ok (interwave-hologram-plan-transfer
                  InterWaveHologramTransferPolicy.
                  0 1 #t #t 3 0 '((0 . 5) (1 . 2)) '((0 . 5)) 5 1 #t 0)))
        (check (inter-wave-hologram-transfer-plan-admitted? ok) => #t)
        (check (inter-wave-hologram-transfer-plan-promoted-coord-count ok) => 2))
      ;; All 9 fail-closed rejection branches
      (check (inter-wave-hologram-transfer-plan-reason
               (interwave-compute-hologram-transfer-plan 0 2 #t #t 3 0 '() '()))
             => 'non-adjacent-causal-wave)
      (check (inter-wave-hologram-transfer-plan-reason
               (interwave-compute-hologram-transfer-plan 0 1 #f #t 3 0 '() '()))
             => 'cross-tenant-interwave-bleed)
      (check (inter-wave-hologram-transfer-plan-reason
               (interwave-compute-hologram-transfer-plan 0 1 #t #f 3 0 '() '()))
             => 'epoch-incoherent)
      (check (inter-wave-hologram-transfer-plan-reason
               (interwave-compute-hologram-transfer-plan 0 1 #t #t 0 0 '() '()))
             => 'no-causal-ancestor-handoff)
      (check (inter-wave-hologram-transfer-plan-reason
               (interwave-compute-hologram-transfer-plan 0 1 #t #t 3 1 '() '()))
             => 'defeated-ancestor-in-handoff)
      (check (inter-wave-hologram-transfer-plan-reason
               (interwave-compute-hologram-transfer-plan 0 1 #t #t 3 0 '() '() spine-zero-ulp?: #f))
             => 'spine-zero-ulp-breached)
      (check (inter-wave-hologram-transfer-plan-reason
               (interwave-compute-hologram-transfer-plan 0 1 #t #t 3 0 '() '() cpu-tape-recompiles: 1))
             => 'cpu-tape-recompile-forbidden)
      (check (inter-wave-hologram-transfer-plan-reason
               (interwave-compute-hologram-transfer-plan 0 1 #t #t 3 0 '() '() num-global-layers: 5 effective-cert-rank: 0))
             => 'global-layer-floor-breached)
      (check (inter-wave-hologram-transfer-plan-reason
               (interwave-compute-hologram-transfer-plan 0 1 #t #t 3 0 '() '() plane0-budget: 0))
             => 'zero-plane0-budget))

    (test-case "AE-3a..3b: Endogenous anti-chatter turn partition admits causal facts and evicts chatter"
      (let* ((part-chat (endogenous-experience-filter-output
                          EndogenousExperienceCommitPolicy.
                          "Hello! Sure, happy to help you today." #f "turn-chat" #f '() '()))
             (part-fact (endogenous-experience-filter-output
                          EndogenousExperienceCommitPolicy.
                          "Sure!\n(assert (delta-chunk-immutable base-cid-01))\n(verify (zero-historical-rewrite 0))"
                          #f "turn-fact" #f '() '())))
        (check (endogenous-experience-partition-chatter-bytes-committed part-chat) => 0)
        (check (endogenous-experience-partition-prompt-injected? part-chat) => #f)
        (check (endogenous-experience-partition-admitted? part-fact) => #t)
        (check (endogenous-experience-partition-reason part-fact) => 'endogenous-verbatim-experience-admitted)
        (check (endogenous-experience-partition-chatter-bytes-committed part-fact) => 0)
        (check (endogenous-experience-partition-defeated-facts-committed part-fact) => 0)))))
