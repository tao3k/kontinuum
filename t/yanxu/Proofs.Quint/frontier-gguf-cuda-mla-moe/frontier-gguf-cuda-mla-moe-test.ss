;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export frontier-gguf-cuda-mla-moe-test)

(def frontier-gguf-cuda-mla-moe-test
  (test-suite "Proofs.Quint frontier-gguf-cuda-mla-moe descriptor contract"
    (test-case "descriptor exposes ADR-0023 Quint Spec #31 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint frontier-gguf-cuda-mla-moe) descriptor))
      (check (.get desc model-id) => 'frontier-gguf-cuda-mla-moe)
      (check (.get desc spec-file)
             => "dev/proofs/quint/frontier-gguf-cuda-mla-moe/frontier_gguf_cuda_mla_moe.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/frontier-gguf-cuda-mla-moe/frontier_gguf_cuda_mla_moe_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
