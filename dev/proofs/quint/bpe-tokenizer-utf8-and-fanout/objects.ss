;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export BpeTokenizerUtf8AndFanoutDescriptor
        BpeTokenizerUtf8AndFanoutFunflow)

(.def BpeTokenizerUtf8AndFanoutDescriptor
  model-id: 'bpe-tokenizer-utf8-and-fanout
  spec-file: "dev/proofs/quint/bpe-tokenizer-utf8-and-fanout/bpe_tokenizer_utf8_and_fanout.qnt"
  adversarial-file: "dev/proofs/quint/bpe-tokenizer-utf8-and-fanout/bpe_tokenizer_utf8_and_fanout_adversarial.qnt"
  invariants: '(invUtf8ContSafe
                invHtProbeBounded
                invSpecialDispatchComplete
                invBpeEmitClamped
                invFanoutSlicesDisjoint
                invAll))

(def BpeTokenizerUtf8AndFanoutFunflow
  (make-formal-proof-funflow
    identity: 'bpe-tokenizer-utf8-and-fanout
    scope-paths: '("csrc/tokenizers/bpe_internal.h"
                   "csrc/tokenizers/hf_bpe_loader.c"
                   "csrc/tokenizers/hf_bpe_encode.c"
                   "csrc/tokenizers/gguf_vocab.c"
                   "models/oracles/spec-batch-oracles.ss"
                   "server/compute-plane/batch-prep.ss")
    quint-spec: "dev/proofs/quint/bpe-tokenizer-utf8-and-fanout/bpe_tokenizer_utf8_and_fanout.qnt"
    quint-adversarial: "dev/proofs/quint/bpe-tokenizer-utf8-and-fanout/bpe_tokenizer_utf8_and_fanout_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/BpeTokenizerUtf8AndFanoutSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/bpe-tokenizer-c11/harness.c")))
