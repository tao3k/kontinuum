;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Models)
        "../../../../models/spec/types.ss")
(export models-llama-test)

(def models-llama-test
  (test-suite "Models.llama POO C4 prototype inheritance & Llama-3.1-8B preset"
    (test-case "Llama-3.1-8B resolves interleaved RoPE, no QKV bias, untied lm_head & GGUF bindings"
      (let* ((spec-mod (.get Models spec))
             (ll-mod (.get Models llama))
             (resolve (.get spec-mod model-spec-resolve-tensor-name))
             (c8b ((.get ll-mod llama31-8b-config))))
        (check (model-arch-config-family c8b) => 'llama)
        (check (model-arch-config-rope-style c8b) => 'interleaved)
        (check (model-arch-config-has-qkv-bias? c8b) => #f)
        (check (model-arch-config-has-qk-norm? c8b) => #f)
        (check (model-arch-config-tie-word-embeddings? c8b) => #f)
        (check (model-arch-config-vocab-size c8b) => 128256)
        (check (resolve c8b 'gguf 'lm-head 0) => "output.weight")
        (check (resolve c8b 'safetensors 'lm-head 0) => "lm_head.weight")))))
