;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export checkpoint-moe-cuda-ssm-test)

(def checkpoint-moe-cuda-ssm-test
  (test-suite "Proofs.Quint checkpoint-moe-cuda-ssm descriptor contract"
    (test-case "descriptor exposes checkpoint-moe-cuda-ssm spec files and 7 invariants"
      (def desc (.get (.get Proofs.Quint checkpoint-moe-cuda-ssm) descriptor))
      (check (.get desc model-id) => 'checkpoint-moe-cuda-ssm)
      (check (.get desc spec-file)
             => "dev/proofs/quint/checkpoint-moe-cuda-ssm/checkpoint_moe_cuda_ssm.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/checkpoint-moe-cuda-ssm/checkpoint_moe_cuda_ssm_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
