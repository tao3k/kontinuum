;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export ptq1-roofline-stress-regime-test)

(def ptq1-roofline-stress-regime-test
  (test-suite "Proofs.Quint ptq1-roofline-stress-regime descriptor contract"
    (test-case "descriptor exposes Quint Spec #48 files and 6 roofline/stress invariants"
      (def desc (.get (.get Proofs.Quint ptq1-roofline-stress-regime) descriptor))
      (check (.get desc model-id) => 'ptq1-roofline-stress-regime)
      (check (.get desc spec-file)
             => "dev/proofs/quint/ptq1-roofline-stress-regime/ptq1_roofline_stress_regime.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/ptq1-roofline-stress-regime/ptq1_roofline_stress_regime_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
