;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export parallel-attention-and-fusion-test)

(def parallel-attention-and-fusion-test
  (test-suite "Proofs.Quint parallel-attention-and-fusion descriptor contract"
    (test-case "descriptor exposes parallel-attention-and-fusion spec files and 7 invariants"
      (def desc (.get (.get Proofs.Quint parallel-attention-and-fusion) descriptor))
      (check (.get desc model-id) => 'parallel-attention-and-fusion)
      (check (.get desc spec-file)
             => "dev/proofs/quint/parallel-attention-and-fusion/parallel_attention_and_fusion.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/parallel-attention-and-fusion/parallel_attention_and_fusion_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
