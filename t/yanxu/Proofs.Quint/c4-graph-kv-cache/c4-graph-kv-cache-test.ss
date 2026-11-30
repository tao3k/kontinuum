;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Proofs.Quint))
(export c4-graph-kv-cache-proof-test)

(def c4-graph-kv-cache-proof-test
  (test-suite "Proofs.Quint.c4-graph-kv-cache descriptor & formal invariant inventory"

    (test-case "mounted Quint Spec #6 declares all 5 ADR-0007 C4 Graph-KV invariants"
      (let* ((mod (.get Proofs.Quint c4-graph-kv-cache))
             (desc (.get mod descriptor))
             (invs (.get desc invariants)))
        (check (.get desc model-id) => 'c4-graph-kv-cache)
        (check (file-exists? (.get desc spec-file)) => #t)
        (check (file-exists? (.get desc adversarial-file)) => #t)
        (check (length invs) => 5)
        (check (and (memq 'invSinkAnchorPinned invs)
                    (memq 'invC4SuffixPrefixStable invs)
                    (memq 'invNoStaleStatePoisoning invs)
                    (memq 'invTier2IndependenceGate invs)
                    (memq 'invEpochRebaseZeroLeak invs)
                    #t)
               => #t)))))
