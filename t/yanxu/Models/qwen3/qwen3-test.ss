;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Models)
        "../../../../models/spec/types.ss")
(export models-qwen3-test)

(def models-qwen3-test
  (test-suite "Models.qwen3 POO C4 inheritance from Qwen2Spec. with QK-RMSNorm override"
    (test-case "Qwen3 inherits NeoX RoPE from Qwen2, drops QKV bias, and enables QK-RMSNorm tensors"
      (let* ((spec-mod (.get Models spec))
             (q3-mod (.get Models qwen3))
             (resolve (.get spec-mod model-spec-resolve-tensor-name))
             (c8b ((.get q3-mod qwen3-8b-config))))
        (check (model-arch-config-family c8b) => 'qwen3)
        (check (model-arch-config-rope-style c8b) => 'neox)
        (check (model-arch-config-norm-kind c8b) => 'rmsnorm-qk)
        (check (model-arch-config-has-qkv-bias? c8b) => #f)
        (check (model-arch-config-has-qk-norm? c8b) => #t)
        (check (model-arch-config-head-dim c8b) => 128)
        (check (resolve c8b 'safetensors 'q-norm 5) => "model.layers.5.self_attn.q_norm.weight")
        (check (resolve c8b 'gguf 'q-norm 5) => "blk.5.attn_q_norm.weight")
        (check (resolve c8b 'gguf 'k-norm 5) => "blk.5.attn_k_norm.weight")))))
