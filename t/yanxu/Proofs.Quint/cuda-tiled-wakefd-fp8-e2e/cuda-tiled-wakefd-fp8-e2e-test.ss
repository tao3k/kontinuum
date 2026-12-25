;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export cuda-tiled-wakefd-fp8-e2e-test)

(def cuda-tiled-wakefd-fp8-e2e-test
  (test-suite "Proofs.Quint cuda-tiled-wakefd-fp8-e2e descriptor contract"
    (test-case "descriptor exposes ADR-0028 Quint Spec #36 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint cuda-tiled-wakefd-fp8-e2e) descriptor))
      (check (.get desc model-id) => 'cuda-tiled-wakefd-fp8-e2e)
      (check (.get desc spec-file)
             => "dev/proofs/quint/cuda-tiled-wakefd-fp8-e2e/cuda_tiled_wakefd_fp8_e2e.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/cuda-tiled-wakefd-fp8-e2e/cuda_tiled_wakefd_fp8_e2e_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
