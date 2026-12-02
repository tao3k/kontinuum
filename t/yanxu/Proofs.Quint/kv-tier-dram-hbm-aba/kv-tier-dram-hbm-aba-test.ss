;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export kv-tier-dram-hbm-aba-test)

(def kv-tier-dram-hbm-aba-test
  (test-suite "Proofs.Quint kv-tier-dram-hbm-aba descriptor contract"
    (test-case "descriptor exposes ADR-0044 Quint Spec #50 files and 5 invariants"
      (def desc (.get (.get Proofs.Quint kv-tier-dram-hbm-aba) descriptor))
      (check (.get desc model-id) => 'kv-tier-dram-hbm-aba)
      (check (.get desc spec-file)
             => "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba_adversarial.qnt")
      (check (length (.get desc invariants)) => 5)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
