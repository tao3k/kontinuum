;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export fanout-speculative-cow-pipeline-proof-test)

(def fanout-speculative-cow-pipeline-proof-test
  (test-suite "Proofs.Quint.fanout-speculative-cow-pipeline descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #7 declares all 6 ADR-0008 / Step C invariants"
      (let* ((mod (.get Proofs.Quint fanout-speculative-cow-pipeline))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'fanout-speculative-cow-pipeline)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 6)
        (check (and (memq 'invHierPrefixRefcountConservation invs)
                    (memq 'invNoSlabUseAfterFree invs)
                    (memq 'invSpecMatchesSerialOracle invs)
                    (memq 'invFanoutFifoTokenOrder invs)
                    (memq 'invInactiveSessionDrained invs)
                    (memq 'invZeroLeakWhenDrained invs)
                    #t)
               => #t)))))
