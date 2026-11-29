;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export lineage-batched-attention-proof-test)

(def lineage-batched-attention-proof-test
  (test-suite "Proofs.Quint.lineage-batched-attention descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #9 declares all 6 Phase E lineage-shared attention invariants"
      (let* ((mod (.get Proofs.Quint lineage-batched-attention))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'lineage-batched-attention)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 6)
        (check (and (memq 'invNoGpuUafOnInvalidation invs)
                    (memq 'invLineageRefcountConservation invs)
                    (memq 'invLineagePrefixHomogeneity invs)
                    (memq 'invLineageZeroUlpOrder invs)
                    (memq 'invSharedKvBandwidthBound invs)
                    (memq 'invZeroLeakWhenIdle invs)
                    #t)
               => #t)))))
