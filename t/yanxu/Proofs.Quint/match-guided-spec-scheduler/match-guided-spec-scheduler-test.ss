;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export match-guided-spec-scheduler-proof-test)

(def match-guided-spec-scheduler-proof-test
  (test-suite "Proofs.Quint.match-guided-spec-scheduler descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #13 declares all 8 Phase I match-guided scheduler & prefill invariants"
      (let* ((mod (.get Proofs.Quint match-guided-spec-scheduler))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'match-guided-spec-scheduler)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 8)
        (check (and (memq 'invZeroWasteOnZeroMatch invs)
                    (memq 'invMatchConfidenceCapped invs)
                    (memq 'invWaveBudgetBounded invs)
                    (memq 'invSlaRooflineProtected invs)
                    (memq 'invPreStageTenantIsolated invs)
                    (memq 'invPrefill0UlpOptimal invs)
                    (memq 'invExactSlabConservation invs)
                    (memq 'invZeroLeakWhenDrained invs)
                    #t)
               => #t)))))
