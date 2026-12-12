;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export speculative-coexec-dfa-sampling-proof-test)

(def speculative-coexec-dfa-sampling-proof-test
  (test-suite "Proofs.Quint.speculative-coexec-dfa-sampling descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #22 declares all 8 ADR-0013 Stage 2 speculative co-execution invariants"
      (let* ((mod (.get Proofs.Quint speculative-coexec-dfa-sampling))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'speculative-coexec-dfa-sampling)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 8)
        (check (and (memq 'invBitExactSerialParity invs)
                    (memq 'invDfaDraftSoundness invs)
                    (memq 'invUnsatFailClosed invs)
                    (memq 'invStopZeroLeak invs)
                    (memq 'invSeedStepMonotone invs)
                    (memq 'invLogprobsExactAlignment invs)
                    (memq 'invCowSlabConservation invs)
                    (memq 'invNoViolations invs)
                    #t)
               => #t)))))
