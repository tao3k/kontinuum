;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export safetensors-mla-cuda-exec-test)

(def safetensors-mla-cuda-exec-test
  (test-suite "Proofs.Quint safetensors-mla-cuda-exec descriptor contract"
    (test-case "descriptor exposes ADR-0024 Quint Spec #32 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint safetensors-mla-cuda-exec) descriptor))
      (check (.get desc model-id) => 'safetensors-mla-cuda-exec)
      (check (.get desc spec-file)
             => "dev/proofs/quint/safetensors-mla-cuda-exec/safetensors_mla_cuda_exec.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/safetensors-mla-cuda-exec/safetensors_mla_cuda_exec_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
