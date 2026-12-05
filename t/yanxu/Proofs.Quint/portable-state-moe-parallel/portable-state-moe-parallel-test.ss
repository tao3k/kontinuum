;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export portable-state-moe-parallel-test)

(def portable-state-moe-parallel-test
  (test-suite "Proofs.Quint portable-state-moe-parallel descriptor contract"
    (test-case "descriptor exposes portable-state-moe-parallel spec files and 7 invariants"
      (def desc (.get (.get Proofs.Quint portable-state-moe-parallel) descriptor))
      (check (.get desc model-id) => 'portable-state-moe-parallel)
      (check (.get desc spec-file)
             => "dev/proofs/quint/portable-state-moe-parallel/portable_state_moe_parallel.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/portable-state-moe-parallel/portable_state_moe_parallel_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
