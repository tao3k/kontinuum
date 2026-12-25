;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Top-Level Model Registry (`models/mtl-graph/registry.ss`).
;;; Loads family-level JSON+POO Top-Level Model Modules (`models/qwen`,
;;; `models/gemma`) and exposes runtime JSON profile extension via
;;; `register-model-json-file!` and `json-proto`.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/model-graph-contract
        :tao3k/kontinuum/models/mtl-graph/compiler
        :tao3k/kontinuum/profiles/inference/model-graph-families
        (only-in :tao3k/kontinuum/profiles/platforms/objects
                 active-machine-profile
                 with-machine-profile))

(export
  json-proto
  json-proto-at
  json-proto-text
  json-proto-datum
  ModelGraphContract
  ModelGraphBase.
  QwenBase.
  Qwen2Profile.
  Qwen3Profile.
  Qwen35Profile.
  Qwen4Profile.
  GemmaBase.
  Gemma4Profile.
  register-model-arch!
  register-model-proto!
  register-model-json-file!
  registered-model-arches
  open-model-session
  open-model-session-for-platform
  model-session-close!
  model-session-reset!
  model-session-vocab-size
  model-session-op-count
  model-session-arch
  model-session-graph
  model-session-eos-ids
  model-session-mtp-draft-fn
  model-session-mtp-advance!
  model-session-mtp-reset!
  model-session-mtp-prefill-chunk!
  model-session-mtp-sync-b1-pre!
  model-session-mtp-rewind!
  model-session-mtp-stash-b1-cooldown!
  model-session-mtp-stash-non-mtp-post-cooldown!
  +mtp-batched-prefill-sync-cap+
  mtp-effective-sync-cap
  model-session-ranked-shortlist-core
  model-session-next-input-tok
  model-session-last-prompt-ids
  model-session-decode-token->utf8!
  model-session-begin-chat!
  model-session-next-piece!)

;; Register built-in declarative Qwen & Gemma family model prototypes.
(register-model-proto! Qwen2Profile.)
(register-model-proto! Qwen3Profile.)
(register-model-proto! Qwen35Profile.)
(register-model-proto! Qwen4Profile.)
(register-model-proto! Gemma4Profile.)

;; Open a model session governed end-to-end by a dual-contract `MachineProfile`
;; (`mach.models` supplies the `ModelGraphContract` prototype;
;; `mach.ops` + `mach.hardware` drive runtime tile dispatch).
(def (open-model-session-for-platform gguf-path
                                      (max-seq-len 2048)
                                      (tok-gguf-path #f)
                                      (machine-profile #f))
  (let ((mach (or machine-profile (active-machine-profile))))
    (.call mach .validate)
    (with-machine-profile mach
      (lambda ()
        (open-model-session
          gguf-path max-seq-len tok-gguf-path
          (lambda (arch)
            (let ((mproto (.call mach .resolve-model arch)))
              (and mproto (compile-model-proto->builder mproto)))))))))
