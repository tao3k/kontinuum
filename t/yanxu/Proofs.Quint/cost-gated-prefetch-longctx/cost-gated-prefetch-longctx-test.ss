;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export cost-gated-prefetch-longctx-proof-test)

(def cost-gated-prefetch-longctx-proof-test
  (test-suite "Proofs.Quint.cost-gated-prefetch-longctx descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #19 declares all 8 Phase O cost-gated prefetch & long-ctx invariants"
      (let* ((mod (.get Proofs.Quint cost-gated-prefetch-longctx))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'cost-gated-prefetch-longctx)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 8)
        (check (and (memq 'invStreamingVictimProtected invs)
                    (memq 'invNoWastefulBatchDefer invs)
                    (memq 'invHeavyCopyOverlapped invs)
                    (memq 'invCopyRateEwmaBounded invs)
                    (memq 'invIdleGpuNeverDefers invs)
                    (memq 'invLongCtxHbmBounded invs)
                    (memq 'invExactO1DualTierConservation invs)
                    (memq 'invZeroLeakOnDrain invs)
                    #t)
               => #t)))))
