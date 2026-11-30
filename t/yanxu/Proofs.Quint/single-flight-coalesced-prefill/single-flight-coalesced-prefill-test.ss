;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export single-flight-coalesced-prefill-proof-test)

(def single-flight-coalesced-prefill-proof-test
  (test-suite "Proofs.Quint.single-flight-coalesced-prefill descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #14 declares all 6 Phase J single-flight & coalesced prefill invariants"
      (let* ((mod (.get Proofs.Quint single-flight-coalesced-prefill))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'single-flight-coalesced-prefill)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 6)
        (check (and (memq 'invNoIncompleteFollowerFork invs)
                    (memq 'invCrossTenantSingleFlightIsolated invs)
                    (memq 'invNoLeaderCancelDeadlock invs)
                    (memq 'invCoalescedPrefillBudgetSafe invs)
                    (memq 'invExactSlabConservation invs)
                    (memq 'invZeroLeakOnDrain invs)
                    #t)
               => #t)))))
