;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export mixed-precision-frontier-safetensors-test)

(def mixed-precision-frontier-safetensors-test
  (test-suite "Proofs.Quint mixed-precision-frontier-safetensors descriptor contract"
    (test-case "descriptor exposes ADR-0033 Quint Spec #41 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint mixed-precision-frontier-safetensors) descriptor))
      (check (.get desc model-id) => 'mixed-precision-frontier-safetensors)
      (check (.get desc spec-file)
             => "dev/proofs/quint/mixed-precision-frontier-safetensors/mixed_precision_frontier_safetensors.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/mixed-precision-frontier-safetensors/mixed_precision_frontier_safetensors_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
