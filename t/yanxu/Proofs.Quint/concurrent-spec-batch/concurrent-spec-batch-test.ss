;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export concurrent-spec-batch-proof-test)

(def concurrent-spec-batch-proof-test
  (test-suite "Proofs.Quint.concurrent-spec-batch descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #10 declares all 6 Phase F coalesced spec batch invariants"
      (let* ((mod (.get Proofs.Quint concurrent-spec-batch))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'concurrent-spec-batch)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 6)
        (check (and (memq 'invExactRefcountConservation invs)
                    (memq 'invNoUseAfterFree invs)
                    (memq 'invDisjointWritableTails invs)
                    (memq 'invNoPostCancelCommit invs)
                    (memq 'invOracleSerialEquivalence invs)
                    (memq 'invZeroLeakWhenDrained invs)
                    #t)
               => #t)))))
