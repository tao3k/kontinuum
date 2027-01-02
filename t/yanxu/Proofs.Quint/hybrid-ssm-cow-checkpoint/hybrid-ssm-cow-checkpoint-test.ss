;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export hybrid-ssm-cow-checkpoint-test)

(def hybrid-ssm-cow-checkpoint-test
  (test-suite "Proofs.Quint hybrid-ssm-cow-checkpoint descriptor contract"
    (test-case "descriptor exposes ADR-0025 Quint Spec #33 files and 7 invariants"
      (def desc (.get (.get Proofs.Quint hybrid-ssm-cow-checkpoint) descriptor))
      (check (.get desc model-id) => 'hybrid-ssm-cow-checkpoint)
      (check (.get desc spec-file)
             => "dev/proofs/quint/hybrid-ssm-cow-checkpoint/hybrid_ssm_cow_checkpoint.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/hybrid-ssm-cow-checkpoint/hybrid_ssm_cow_checkpoint_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
