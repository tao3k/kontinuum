;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export kv-tier-dram-hbm-aba-test)

(def kv-tier-dram-hbm-aba-test
  (test-suite "Proofs.Quint kv-tier-dram-hbm-aba descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0044 Quint #50, Lean & CBMC #13 scope"
      (def mod (.get Proofs.Quint kv-tier-dram-hbm-aba))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'kv-tier-dram-hbm-aba)
      (check (.get desc spec-file)
             => "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba_adversarial.qnt")
      (check (length (.get desc invariants)) => 5)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'kv-tier-dram-hbm-aba)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/core/arena_dram.c")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
