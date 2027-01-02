;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export fp8-blockscale-cuda-async-moe-test)

(def fp8-blockscale-cuda-async-moe-test
  (test-suite "Proofs.Quint fp8-blockscale-cuda-async-moe descriptor contract"
    (test-case "descriptor exposes ADR-0027 Quint Spec #35 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint fp8-blockscale-cuda-async-moe) descriptor))
      (check (.get desc model-id) => 'fp8-blockscale-cuda-async-moe)
      (check (.get desc spec-file)
             => "dev/proofs/quint/fp8-blockscale-cuda-async-moe/fp8_blockscale_cuda_async_moe.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/fp8-blockscale-cuda-async-moe/fp8_blockscale_cuda_async_moe_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
