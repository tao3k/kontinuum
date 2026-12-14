;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Qwen Model-Family POO Prototypes (`models/qwen/objects.ss`).
;;; Consolidates Qwen2/Qwen2.5, Qwen3, Qwen3.5/3.8 Hybrid-GDN, and Qwen4
;;; `json-proto` Metal graph profiles under ONE single `models/qwen/` module.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/spec/objects
        :tao3k/kontinuum/models/hybrid-ssm/objects
        :tao3k/kontinuum/profiles/inference/weight-binding-core
        :tao3k/kontinuum/models/profile/objects
        :tao3k/kontinuum/profiles/inference/model-graph-families)

(export QwenBase.
        Qwen2Spec.
        Qwen25-3B-Instruct.
        Qwen3Spec.
        Qwen3-4B.
        Qwen3-8B.
        Qwen35Profile.
        Qwen2Profile.
        Qwen3Profile.
        Qwen4Profile.
        qwen25-3b-config
        qwen3-4b-config
        qwen3-8b-config
        qwen35-weight-binding-table)

;; ── Qwen2 / Qwen2.5 ────────────────────────────────────────────────────────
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

(.def (Qwen25-3B-Instruct. @ Qwen2Spec.)
  name: "Qwen/Qwen2.5-3B-Instruct"
  n-layers: 36
  hidden-dim: 2048
  n-heads: 16
  n-kv-heads: 2
  ffn-dim: 11008)

(def (qwen25-3b-config) => model-arch-config (model-spec->config Qwen25-3B-Instruct.))

;; ── Qwen3 (inherits NeoX RoPE from Qwen2Spec., drops QKV bias, enables QK-Norm)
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

;; ── Qwen3.5 / Qwen3.8-27B Hybrid Gated DeltaNet Profile ───────────────────
(.def (Qwen35Profile. @ [HybridDeltaNetGQASpec. ModelProfile.])
  profile-id: 'qwen35-27b-ptq1
  name: "Qwen3.5/3.8-27B-Hybrid-GDN"
  n-layers: 64
  hidden-dim: 5120
  n-heads: 24
  n-kv-heads: 4
  ffn-dim: 17408
  vocab-size: 248320
  weight-dtype: 'ptq1_0
  decoupled-ssm?: #t
  ssm-slot-bytes: 44826624
  kv-block-bytes: 2228224
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-plus-kssm
  default-rope-neox?: #t
  ssm-q-scale-inv-sqrt?: #t
  explicit-rope-policy?: #t
  explicit-ssm-q-scale?: #t)

(def (qwen35-weight-binding-table) => compiled-weight-binding-table
  (lower-model-profile Qwen35Profile. 1))
