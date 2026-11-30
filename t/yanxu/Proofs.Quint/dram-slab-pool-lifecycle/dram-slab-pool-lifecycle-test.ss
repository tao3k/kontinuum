;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export dram-slab-pool-lifecycle-proof-test)

(def dram-slab-pool-lifecycle-proof-test
  (test-suite "Proofs.Quint.dram-slab-pool-lifecycle descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #20 declares all 8 Phase P zero-fault DRAM slab-pool invariants"
      (let* ((mod (.get Proofs.Quint dram-slab-pool-lifecycle))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'dram-slab-pool-lifecycle)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 8)
        (check (and (memq 'invDisjointPoolAndLiveDram invs)
                    (memq 'invNoTrimWhileLiveOrCopying invs)
                    (memq 'invFullOverwriteOnPoolReuse invs)
                    (memq 'invExactDramPoolConservation invs)
                    (memq 'invFallbackUnpooledSafe invs)
                    (memq 'invRestore0UlpExact invs)
                    (memq 'invNoHbmOverflow invs)
                    (memq 'invZeroLeakAfterDrainAndTrim invs)
                    #t)
               => #t)))))
