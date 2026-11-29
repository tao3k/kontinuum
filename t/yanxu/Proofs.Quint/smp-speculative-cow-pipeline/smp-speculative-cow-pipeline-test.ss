;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export smp-speculative-cow-pipeline-proof-test)

(def smp-speculative-cow-pipeline-proof-test
  (test-suite "Proofs.Quint.smp-speculative-cow-pipeline descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #7 declares all 6 ADR-0008 / Step C invariants"
      (let* ((mod (.get Proofs.Quint smp-speculative-cow-pipeline))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'smp-speculative-cow-pipeline)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 6)
        (check (and (memq 'invHierPrefixRefcountConservation invs)
                    (memq 'invNoSlabUseAfterFree invs)
                    (memq 'invSpecMatchesSerialOracle invs)
                    (memq 'invSmpFifoTokenOrder invs)
                    (memq 'invInactiveSessionDrained invs)
                    (memq 'invZeroLeakWhenDrained invs)
                    #t)
               => #t)))))
