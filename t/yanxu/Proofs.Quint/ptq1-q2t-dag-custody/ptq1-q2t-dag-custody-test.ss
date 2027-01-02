;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export ptq1-q2t-dag-custody-test)

(def ptq1-q2t-dag-custody-test
  (test-suite "Proofs.Quint ptq1-q2t-dag-custody descriptor contract"
    (test-case "descriptor exposes Quint Spec #44 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint ptq1-q2t-dag-custody) descriptor))
      (check (.get desc model-id) => 'ptq1-q2t-dag-custody)
      (check (.get desc spec-file)
             => "dev/proofs/quint/ptq1-q2t-dag-custody/ptq1_q2t_dag_custody.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/ptq1-q2t-dag-custody/ptq1_q2t_dag_custody_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
