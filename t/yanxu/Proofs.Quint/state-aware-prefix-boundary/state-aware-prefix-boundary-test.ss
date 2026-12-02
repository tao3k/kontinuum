;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export state-aware-prefix-boundary-test)

(def state-aware-prefix-boundary-test
  (test-suite "Proofs.Quint state-aware-prefix-boundary descriptor contract"
    (test-case "descriptor exposes ADR-0030 Quint Spec #38 files and 7 invariants"
      (def desc (.get (.get Proofs.Quint state-aware-prefix-boundary) descriptor))
      (check (.get desc model-id) => 'state-aware-prefix-boundary)
      (check (.get desc spec-file)
             => "dev/proofs/quint/state-aware-prefix-boundary/state_aware_prefix_boundary.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/state-aware-prefix-boundary/state_aware_prefix_boundary_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
