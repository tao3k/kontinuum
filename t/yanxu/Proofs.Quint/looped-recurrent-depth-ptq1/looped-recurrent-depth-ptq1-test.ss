;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export looped-recurrent-depth-ptq1-test)

(def looped-recurrent-depth-ptq1-test
  (test-suite "Proofs.Quint looped-recurrent-depth-ptq1 descriptor contract"
    (test-case "descriptor exposes Quint Spec #43 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint looped-recurrent-depth-ptq1) descriptor))
      (check (.get desc model-id) => 'looped-recurrent-depth-ptq1)
      (check (.get desc spec-file)
             => "dev/proofs/quint/looped-recurrent-depth-ptq1/looped_recurrent_depth_ptq1.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/looped-recurrent-depth-ptq1/looped_recurrent_depth_ptq1_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
