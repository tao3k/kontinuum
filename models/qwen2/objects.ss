;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Qwen2 / Qwen2.5 Model-Family Prototype (`Qwen2Spec.`) inheriting via
;;; Gerbil-POO C4 linearization from `TransformerSpec.`.
(import :clan/poo/object
        "../spec/types.ss"
        "../spec/objects.ss")
(export Qwen2Spec.
        Qwen25-0.5B-Instruct.
        Qwen25-3B-Instruct.
        qwen25-0.5b-config
        qwen25-3b-config)

(.def (Qwen2Spec. @ TransformerSpec.)
  family: 'qwen2
  name: "Qwen2-Base"
  rope-style: 'neox
  norm-kind: 'rmsnorm
  has-qkv-bias?: #t
  has-qk-norm?: #f
  tie-word-embeddings?: #t
  rms-eps: 1e-6
  rope-theta: 1000000.0
  vocab-size: 151936)

(.def (Qwen25-0.5B-Instruct. @ Qwen2Spec.)
  name: "Qwen/Qwen2.5-0.5B-Instruct"
  n-layers: 24
  hidden-dim: 896
  n-heads: 14
  n-kv-heads: 2
  ffn-dim: 4864)

(.def (Qwen25-3B-Instruct. @ Qwen2Spec.)
  name: "Qwen/Qwen2.5-3B-Instruct"
  n-layers: 36
  hidden-dim: 2048
  n-heads: 16
  n-kv-heads: 2
  ffn-dim: 11008)

(def (qwen25-0.5b-config) => model-arch-config (model-spec->config Qwen25-0.5B-Instruct.))
(def (qwen25-3b-config)   => model-arch-config (model-spec->config Qwen25-3B-Instruct.))
