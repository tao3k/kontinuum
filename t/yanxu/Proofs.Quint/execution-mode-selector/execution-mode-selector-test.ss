;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export execution-mode-selector-proof-test)

(def execution-mode-selector-proof-test
  (test-suite "Proofs.Quint.execution-mode-selector descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #11 declares all 7 Phase G execution-mode selector invariants"
      (let* ((mod (.get Proofs.Quint execution-mode-selector))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'execution-mode-selector)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 7)
        (check (and (memq 'invExactRefcountConservation invs)
                    (memq 'invCostDominanceSelection invs)
                    (memq 'invNoRidgeOverloadRegression invs)
                    (memq 'invSlaBudgetRespected invs)
                    (memq 'invDisjointWritableTails invs)
                    (memq 'invBoundedSwitchRate invs)
                    (memq 'invZeroLeakWhenDrained invs)
                    #t)
               => #t)))))
