;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Models)
        "../../../../models/spec/types.ss")
(export models-qwen2-test)

(def models-qwen2-test
  (test-suite "Models.qwen2 POO C4 prototype inheritance & Qwen2.5 presets"
    (test-case "Qwen2.5-0.5B and 3B presets match exact dimensions, QKV bias, and FP16 KV slab bytes"
      (let* ((spec-mod (.get Models spec))
             (q2-mod (.get Models qwen2))
             (kv-bytes (.get spec-mod model-spec-kv-block-bytes))
             (resolve (.get spec-mod model-spec-resolve-tensor-name))
             (c05 ((.get q2-mod qwen25-0.5b-config)))
             (c3b ((.get q2-mod qwen25-3b-config))))
        (check (model-arch-config-family c05) => 'qwen2)
        (check (model-arch-config-n-layers c05) => 24)
        (check (model-arch-config-head-dim c05) => 64)
        (check (model-arch-config-has-qkv-bias? c05) => #t)
        (check (model-arch-config-has-qk-norm? c05) => #f)
        (check (model-arch-config-n-layers c3b) => 36)
        (check (model-arch-config-head-dim c3b) => 128)
        ;; 3B FP16 KV: 36 layers * 16 toks * 2(K/V) * 256 kv_dim * 2B = 589,824 B (36 KB/tok)
        (check (kv-bytes c3b 16 'f16) => 589824)
        (check (resolve c05 'gguf 'bq 3) => "blk.3.attn_q.bias")
        (check (resolve c05 'safetensors 'bq 3) => "model.layers.3.self_attn.q_proj.bias")))))
