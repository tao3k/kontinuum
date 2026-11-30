;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export async-prefetch-envelope-itl-proof-test)

(def async-prefetch-envelope-itl-proof-test
  (test-suite "Proofs.Quint.async-prefetch-envelope-itl descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #18 declares all 8 Phase N async prefetch & ITL self-healing invariants"
      (let* ((mod (.get Proofs.Quint async-prefetch-envelope-itl))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'async-prefetch-envelope-itl)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 8)
        (check (and (memq 'invDisjointPrefetchAndGpuSlabs invs)
                    (memq 'invNoPrematureFreeWhileCopying invs)
                    (memq 'invPrefetchCommit0UlpExact invs)
                    (memq 'invExactDualTierAndReservedConservation invs)
                    (memq 'invZeroLeakOnDrain invs)
                    (memq 'invOperatorPinnedBudgetImmutable invs)
                    (memq 'invItlBudgetBoundsAndMonotoneHeal invs)
                    (memq 'invCorruptZeroSampleRejected invs)
                    #t)
               => #t)))))
