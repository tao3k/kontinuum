;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export metal-frontier-fusion-test)

(def metal-frontier-fusion-test
  (test-suite "Proofs.Quint metal-frontier-fusion descriptor contract"
    (test-case "descriptor exposes ADR-0035 Quint Spec #43 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint metal-frontier-fusion) descriptor))
      (check (.get desc model-id) => 'metal-frontier-fusion)
      (check (.get desc spec-file)
             => "dev/proofs/quint/metal-frontier-fusion/metal_frontier_fusion.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/metal-frontier-fusion/metal_frontier_fusion_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
