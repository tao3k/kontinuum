;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export hybrid-ssm-simd-lineage-rollback-test)

(def hybrid-ssm-simd-lineage-rollback-test
  (test-suite "Proofs.Quint hybrid-ssm-simd-lineage-rollback descriptor contract"
    (test-case "descriptor exposes hybrid-ssm-simd-lineage-rollback spec files and 7 invariants"
      (def desc (.get (.get Proofs.Quint hybrid-ssm-simd-lineage-rollback) descriptor))
      (check (.get desc model-id) => 'hybrid-ssm-simd-lineage-rollback)
      (check (.get desc spec-file)
             => "dev/proofs/quint/hybrid-ssm-simd-lineage-rollback/hybrid_ssm_simd_lineage_rollback.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/hybrid-ssm-simd-lineage-rollback/hybrid_ssm_simd_lineage_rollback_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
