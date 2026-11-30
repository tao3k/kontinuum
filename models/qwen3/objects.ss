;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Qwen3 Model-Family Prototype (`Qwen3Spec.`) inheriting via Gerbil-POO C4
;;; from `Qwen2Spec.`: drops QKV bias and enables per-head QK-RMSNorm (`has-qk-norm? = #t`).
(import :clan/poo/object
        "../spec/types.ss"
        "../spec/objects.ss"
        "../qwen2/objects.ss")
(export Qwen3Spec.
        Qwen3-4B.
        Qwen3-8B.
        qwen3-4b-config
        qwen3-8b-config)

(.def (Qwen3Spec. @ Qwen2Spec.)
  family: 'qwen3
  name: "Qwen3-Base"
  norm-kind: 'rmsnorm-qk
  has-qkv-bias?: #f
  has-qk-norm?: #t)

(.def (Qwen3-4B. @ Qwen3Spec.)
  name: "Qwen/Qwen3-4B"
  n-layers: 36
  hidden-dim: 2560
  n-heads: 32
  n-kv-heads: 8
  ffn-dim: 9728
  tie-word-embeddings?: #t)

(.def (Qwen3-8B. @ Qwen3Spec.)
  name: "Qwen/Qwen3-8B"
  n-layers: 36
  hidden-dim: 4096
  n-heads: 32
  n-kv-heads: 8
  ffn-dim: 12288
  tie-word-embeddings?: #f)

(def (qwen3-4b-config) => model-arch-config (model-spec->config Qwen3-4B.))
(def (qwen3-8b-config) => model-arch-config (model-spec->config Qwen3-8B.))
