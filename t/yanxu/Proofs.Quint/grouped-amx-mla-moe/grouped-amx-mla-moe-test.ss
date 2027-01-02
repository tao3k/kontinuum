;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export grouped-amx-mla-moe-test)

(def grouped-amx-mla-moe-test
  (test-suite "Proofs.Quint grouped-amx-mla-moe descriptor contract"
    (test-case "descriptor exposes ADR-0022 Quint Spec #30 files and 7 invariants"
      (def desc (.get (.get Proofs.Quint grouped-amx-mla-moe) descriptor))
      (check (.get desc model-id) => 'grouped-amx-mla-moe)
      (check (.get desc spec-file)
             => "dev/proofs/quint/grouped-amx-mla-moe/grouped_amx_mla_moe.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/grouped-amx-mla-moe/grouped_amx_mla_moe_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
