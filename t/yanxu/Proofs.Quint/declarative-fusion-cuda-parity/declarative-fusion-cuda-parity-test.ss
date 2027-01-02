;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export declarative-fusion-cuda-parity-test)

(def declarative-fusion-cuda-parity-test
  (test-suite "Proofs.Quint declarative-fusion-cuda-parity descriptor contract"
    (test-case "descriptor exposes ADR-0036 Quint Spec #44 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint declarative-fusion-cuda-parity) descriptor))
      (check (.get desc model-id) => 'declarative-fusion-cuda-parity)
      (check (.get desc spec-file)
             => "dev/proofs/quint/declarative-fusion-cuda-parity/declarative_fusion_cuda_parity.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/declarative-fusion-cuda-parity/declarative_fusion_cuda_parity_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
