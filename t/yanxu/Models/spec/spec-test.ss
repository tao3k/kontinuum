;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get .cc)
        (only-in "../../../../init.ss" Models)
        "../../../../models/spec/types.ss")
(export models-spec-test)

(def models-spec-test
  (test-suite "Models.spec POO C4 prototype contract, KV block sizing & HF/GGUF tensor maps"
    (test-case "TransformerSpec. builds valid model-arch-config and rejects malformed contracts"
      (let* ((mod (.get Models spec))
             (tspec (.get mod TransformerSpec.))
             (to-cfg (.get mod model-spec->config))
             (kv-bytes (.get mod model-spec-kv-block-bytes))
             (resolve (.get mod model-spec-resolve-tensor-name))
             (cfg (to-cfg tspec)))
        (check (model-arch-config? cfg) => #t)
        (check (model-arch-config-head-dim cfg) => 64)
        (check (kv-bytes cfg 16 'f16) => 16384)
        (check (resolve cfg 'safetensors 'wq 0) => "model.layers.0.self_attn.q_proj.weight")
        (check (resolve cfg 'gguf 'wq 0) => "blk.0.attn_q.weight")
        (check (resolve cfg 'gguf 'tok-embed 0) => "token_embd.weight")
        ;; Sealed contract rejects invalid attention kind!
        (let ((bad (.cc tspec attention-kind: 'bogus)))
          (check (with-catch (lambda (_e) 'rejected) (lambda () (to-cfg bad) 'ok))
                 => 'rejected))))))
