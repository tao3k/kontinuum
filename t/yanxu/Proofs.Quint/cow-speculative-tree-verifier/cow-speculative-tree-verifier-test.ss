;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export cow-speculative-tree-verifier-proof-test)

(def cow-speculative-tree-verifier-proof-test
  (test-suite "Proofs.Quint.cow-speculative-tree-verifier descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #8 declares all 6 Step D multi-branch COW speculative tree invariants"
      (let* ((mod (.get Proofs.Quint cow-speculative-tree-verifier))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'cow-speculative-tree-verifier)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 6)
        (check (and (memq 'invExactTreeSlabConservation invs)
                    (memq 'invNoTreeSlabUaf invs)
                    (memq 'invUniqueOracleWinner invs)
                    (memq 'invBranchPrivateTailIsolated invs)
                    (memq 'invCommittedMaskAndOracleSafe invs)
                    (memq 'invZeroLeakOnTreeClose invs)
                    #t)
               => #t)))))
