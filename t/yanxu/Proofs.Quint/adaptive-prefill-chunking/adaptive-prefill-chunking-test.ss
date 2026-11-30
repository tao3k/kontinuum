;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export adaptive-prefill-chunking-proof-test)

(def adaptive-prefill-chunking-proof-test
  (test-suite "Proofs.Quint.adaptive-prefill-chunking descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #16 declares all 8 Phase L adaptive prefill chunking invariants"
      (let* ((mod (.get Proofs.Quint adaptive-prefill-chunking))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'adaptive-prefill-chunking)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 8)
        (check (and (memq 'invDecodeItlBounded invs)
                    (memq 'invUrgentItlGuard invs)
                    (memq 'invBatchCapSafe invs)
                    (memq 'invArenaReserveSafe invs)
                    (memq 'invLazyCpuScratchSafe invs)
                    (memq 'invChunkBoundary0UlpExact invs)
                    (memq 'invExactSlabConservation invs)
                    (memq 'invZeroLeakOnDrain invs)
                    #t)
               => #t)))))
