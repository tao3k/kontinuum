;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export lineage-trajectory-speculator-proof-test)

(def lineage-trajectory-speculator-proof-test
  (test-suite "Proofs.Quint.lineage-trajectory-speculator descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #12 declares all 6 Phase H lineage trajectory & occupancy tile invariants"
      (let* ((mod (.get Proofs.Quint lineage-trajectory-speculator))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'lineage-trajectory-speculator)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 6)
        (check (and (memq 'invZeroCrossTenantLeak invs)
                    (memq 'invPoisonCannotAlterOutput invs)
                    (memq 'invBoundedPoolMemory invs)
                    (memq 'invOccupancyTile0Ulp invs)
                    (memq 'invExactSlabConservation invs)
                    (memq 'invZeroLeakWhenDrained invs)
                    #t)
               => #t)))))
