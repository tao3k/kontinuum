;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export cuda-bounded-smem-flash-attn-test)

(def cuda-bounded-smem-flash-attn-test
  (test-suite "Proofs.Quint cuda-bounded-smem-flash-attn descriptor contract"
    (test-case "descriptor exposes ADR-0032 Quint Spec #40 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint cuda-bounded-smem-flash-attn) descriptor))
      (check (.get desc model-id) => 'cuda-bounded-smem-flash-attn)
      (check (.get desc spec-file)
             => "dev/proofs/quint/cuda-bounded-smem-flash-attn/cuda_bounded_smem_flash_attn.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/cuda-bounded-smem-flash-attn/cuda_bounded_smem_flash_attn_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
