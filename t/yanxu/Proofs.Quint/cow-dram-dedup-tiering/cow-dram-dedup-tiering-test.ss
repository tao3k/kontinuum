;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export cow-dram-dedup-tiering-proof-test)

(def cow-dram-dedup-tiering-proof-test
  (test-suite "Proofs.Quint.cow-dram-dedup-tiering descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #21 declares all 8 Phase Q COW-dedup two-tier invariants"
      (let* ((mod (.get Proofs.Quint cow-dram-dedup-tiering))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'cow-dram-dedup-tiering)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 8)
        (check (and (memq 'invExactHbmAndDramRefcountConservation invs)
                    (memq 'invNoDuplicateSharedDramCopy invs)
                    (memq 'invCowReconvergentRestorePreservesSharing invs)
                    (memq 'invWriteSplitBreaksStaleDramAlias invs)
                    (memq 'invNoPrematureUnfinishedReconverge invs)
                    (memq 'invNoDramSlotUafOrDoubleAlloc invs)
                    (memq 'invExact0UlpMultiTenantParity invs)
                    (memq 'invZeroLeakOnDrainAndTrim invs)
                    #t)
               => #t)))))
