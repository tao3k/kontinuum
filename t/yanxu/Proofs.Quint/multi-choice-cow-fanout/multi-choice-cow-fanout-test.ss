;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/kontinuum/init Proofs.Quint))
(export multi-choice-cow-fanout-test)

(def multi-choice-cow-fanout-test
  (test-suite "Proofs.Quint multi-choice-cow-fanout descriptor contract"
    (test-case "descriptor exposes ADR-0018 Quint Spec #26 files and 8 invariants"
      (def desc (.get (.get Proofs.Quint multi-choice-cow-fanout) descriptor))
      (check (.get desc model-id) => 'multi-choice-cow-fanout)
      (check (.get desc spec-file)
             => "dev/proofs/quint/multi-choice-cow-fanout/multi_choice_cow_fanout.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/multi-choice-cow-fanout/multi_choice_cow_fanout_adversarial.qnt")
      (check (length (.get desc invariants)) => 8)
      (check (and (memq 'invExactSlabRefConservation (.get desc invariants)) #t) => #t)
      (check (and (memq 'invZeroCopyPromptSharing (.get desc invariants)) #t) => #t)
      (check (and (memq 'invSubSeedBijectionAndCompat (.get desc invariants)) #t) => #t)
      (check (and (memq 'invDfaDominatesLogitBias (.get desc invariants)) #t) => #t)
      (check (and (memq 'invTerminalZeroLeak (.get desc invariants)) #t) => #t)
      (check (and (memq 'invNoOrphanedSiblings (.get desc invariants)) #t) => #t)
      (check (and (memq 'invUsageSinglePromptCount (.get desc invariants)) #t) => #t)
      (check (and (memq 'invCompleteIndexCoverage (.get desc invariants)) #t) => #t))))
