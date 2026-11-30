;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export kv-tiering-closed-loop-itl-proof-test)

(def kv-tiering-closed-loop-itl-proof-test
  (test-suite "Proofs.Quint.kv-tiering-closed-loop-itl descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #17 declares all 8 Phase M two-tier KV & closed-loop ITL invariants"
      (let* ((mod (.get Proofs.Quint kv-tiering-closed-loop-itl))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'kv-tiering-closed-loop-itl)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 8)
        (check (and (memq 'invTierExclusivity invs)
                    (memq 'invNoGpuInflightOffload invs)
                    (memq 'invOffloadRestore0UlpExact invs)
                    (memq 'invHbmCapacityBounded invs)
                    (memq 'invExactDualTierConservation invs)
                    (memq 'invZeroLeakOnDrain invs)
                    (memq 'invEwmaScaleBounded invs)
                    (memq 'invClosedLoopMixedItlSafe invs)
                    #t)
               => #t)))))
