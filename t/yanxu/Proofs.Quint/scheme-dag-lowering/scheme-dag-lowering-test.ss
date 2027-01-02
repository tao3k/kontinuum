;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export scheme-dag-lowering-test)

(def scheme-dag-lowering-test
  (test-suite "Proofs.Quint scheme-dag-lowering descriptor contract"
    (test-case "descriptor exposes scheme-dag-lowering spec files and 7 invariants"
      (def desc (.get (.get Proofs.Quint scheme-dag-lowering) descriptor))
      (check (.get desc model-id) => 'scheme-dag-lowering)
      (check (.get desc spec-file)
             => "dev/proofs/quint/scheme-dag-lowering/scheme_dag_lowering.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/scheme-dag-lowering/scheme_dag_lowering_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
