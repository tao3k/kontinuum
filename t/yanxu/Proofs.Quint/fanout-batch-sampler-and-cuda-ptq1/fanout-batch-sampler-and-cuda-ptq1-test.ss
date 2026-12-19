;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export fanout-batch-sampler-and-cuda-ptq1-test)

(def fanout-batch-sampler-and-cuda-ptq1-test
  (test-suite "Proofs.Quint fanout-batch-sampler-and-cuda-ptq1 descriptor contract"
    (test-case "descriptor exposes fanout-batch-sampler-and-cuda-ptq1 spec files and 7 invariants"
      (def desc (.get (.get Proofs.Quint fanout-batch-sampler-and-cuda-ptq1) descriptor))
      (check (.get desc model-id) => 'fanout-batch-sampler-and-cuda-ptq1)
      (check (.get desc spec-file)
             => "dev/proofs/quint/fanout-batch-sampler-and-cuda-ptq1/fanout_batch_sampler_and_cuda_ptq1.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/fanout-batch-sampler-and-cuda-ptq1/fanout_batch_sampler_and_cuda_ptq1_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
