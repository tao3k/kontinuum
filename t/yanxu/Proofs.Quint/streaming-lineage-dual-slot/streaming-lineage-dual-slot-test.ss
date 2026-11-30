;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export streaming-lineage-dual-slot-proof-test)

(def streaming-lineage-dual-slot-proof-test
  (test-suite "Proofs.Quint.streaming-lineage-dual-slot descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #15 declares all 7 Phase K streaming lineage & dual-slot invariants"
      (let* ((mod (.get Proofs.Quint streaming-lineage-dual-slot))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'streaming-lineage-dual-slot)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 7)
        (check (and (memq 'invDualSlotLogitsIsolated invs)
                    (memq 'invDisjointActiveSlotRequests invs)
                    (memq 'invStrictFifoDualSlotRetire invs)
                    (memq 'invNoUnverifiedOrTentativeStreamPublish invs)
                    (memq 'invProducerSaltedStreamPoolIsolation invs)
                    (memq 'invExactSlabConservation invs)
                    (memq 'invZeroLeakOnDrain invs)
                    #t)
               => #t)))))
