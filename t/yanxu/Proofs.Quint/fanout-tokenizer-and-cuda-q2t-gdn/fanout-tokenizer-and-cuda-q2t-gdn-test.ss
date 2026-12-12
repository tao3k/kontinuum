;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export fanout-tokenizer-and-cuda-q2t-gdn-test)

(def fanout-tokenizer-and-cuda-q2t-gdn-test
  (test-suite "Proofs.Quint fanout-tokenizer-and-cuda-q2t-gdn descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint, Lean 4 & 3 CBMC harnesses"
      (def mod (.get Proofs.Quint fanout-tokenizer-and-cuda-q2t-gdn))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'fanout-tokenizer-and-cuda-q2t-gdn)
      (check (.get desc spec-file)
             => "dev/proofs/quint/fanout-tokenizer-and-cuda-q2t-gdn/fanout_tokenizer_and_cuda_q2t_gdn.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/fanout-tokenizer-and-cuda-q2t-gdn/fanout_tokenizer_and_cuda_q2t_gdn_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'fanout-tokenizer-and-cuda-q2t-gdn)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 6)
      (check ((.get ff matches-paths?) '("csrc/tokenizers/hf_bpe_encode.c")) => #t)
      (check ((.get ff matches-paths?) '("csrc/backends/cuda/cuda_q2t_fast.cuh")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
