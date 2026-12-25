;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export closed-loop-dag-and-splitk-test)

(def closed-loop-dag-and-splitk-test
  (test-suite "Proofs.Quint closed-loop-dag-and-splitk descriptor contract"
    (test-case "descriptor exposes closed-loop-dag-and-splitk spec files and 7 invariants"
      (def desc (.get (.get Proofs.Quint closed-loop-dag-and-splitk) descriptor))
      (check (.get desc model-id) => 'closed-loop-dag-and-splitk)
      (check (.get desc spec-file)
             => "dev/proofs/quint/closed-loop-dag-and-splitk/closed_loop_dag_and_splitk.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/closed-loop-dag-and-splitk/closed_loop_dag_and_splitk_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
