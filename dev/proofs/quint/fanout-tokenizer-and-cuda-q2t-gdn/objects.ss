;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export FanoutTokenizerAndCudaQ2tGdnDescriptor
        FanoutTokenizerAndCudaQ2tGdnFunflow)

(.def FanoutTokenizerAndCudaQ2tGdnDescriptor
  model-id: 'fanout-tokenizer-and-cuda-q2t-gdn
  spec-file: "dev/proofs/quint/fanout-tokenizer-and-cuda-q2t-gdn/fanout_tokenizer_and_cuda_q2t_gdn.qnt"
  adversarial-file: "dev/proofs/quint/fanout-tokenizer-and-cuda-q2t-gdn/fanout_tokenizer_and_cuda_q2t_gdn_adversarial.qnt"
  invariants: '(invFanoutDisjointAndBitExact
                invTokenizerSpecialAndUtf8Safety
                invQ2tLosslessAndAligned
                invCudaGdnF16Custody
                invEpochMonotone
                invAll))

(def FanoutTokenizerAndCudaQ2tGdnFunflow
  (make-formal-proof-funflow
    identity: 'fanout-tokenizer-and-cuda-q2t-gdn
    scope-paths: '("csrc/tokenizers/bpe_internal.h"
                   "csrc/tokenizers/hf_bpe_loader.c"
                   "csrc/tokenizers/gguf_vocab.c"
                   "csrc/tokenizers/hf_bpe_encode.c"
                   "csrc/backends/cuda/cuda_q2t_fast.cuh"
                   "csrc/backends/cuda/cuda_hybrid_ssm.cuh"
                   "csrc/include/kont_dag_desc.h"
                   "compiler/graph-ir/dag-lowerer.ss"
                   "server/compute-plane/batch-prep.ss"
                   "models/oracles/tokenizer-and-ternary-oracles.ss")
    quint-spec: "dev/proofs/quint/fanout-tokenizer-and-cuda-q2t-gdn/fanout_tokenizer_and_cuda_q2t_gdn.qnt"
    quint-adversarial: "dev/proofs/quint/fanout-tokenizer-and-cuda-q2t-gdn/fanout_tokenizer_and_cuda_q2t_gdn_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/FanoutTokenizerAndCudaQ2tGdn.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/bpe-special-slice-c11/harness.c"
                      "dev/proofs/cbmc/hybrid-ssm-layout-c11/harness.c"
                      "dev/proofs/cbmc/scheme-dag-desc-c11/harness.c")))
