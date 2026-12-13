;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Llama 3 / 3.1 Model-Family Prototype (`LlamaSpec.`) inheriting via
;;; Gerbil-POO C4 linearization from `TransformerSpec.`.
(import :clan/poo/object
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/spec/objects)
(export LlamaSpec.
        Llama31-8B-Instruct.
        llama31-8b-config)

(.def (LlamaSpec. @ TransformerSpec.)
  family: 'llama
  name: "Llama-Base"
  rope-style: 'interleaved
  norm-kind: 'rmsnorm
  has-qkv-bias?: #f
  has-qk-norm?: #f
  tie-word-embeddings?: #f
  rms-eps: 1e-5
  rope-theta: 500000.0
  vocab-size: 128256)

(.def (Llama31-8B-Instruct. @ LlamaSpec.)
  name: "meta-llama/Llama-3.1-8B-Instruct"
  n-layers: 32
  hidden-dim: 4096
  n-heads: 32
  n-kv-heads: 8
  ffn-dim: 14336)

(def (llama31-8b-config) => model-arch-config (model-spec->config Llama31-8B-Instruct.))
