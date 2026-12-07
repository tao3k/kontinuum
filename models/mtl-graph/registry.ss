;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Top-Level Model Registry (`models/mtl-graph/registry.ss`).
;;; Loads family-level JSON+POO Top-Level Model Modules (`models/qwen`,
;;; `models/gemma`) and exposes runtime JSON profile extension via
;;; `register-model-json-file!` and `json-proto`.

(import :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/models/mtl-graph/contract
        :tao3k/kontinuum/models/mtl-graph/compiler
        :tao3k/kontinuum/models/qwen/module
        :tao3k/kontinuum/models/gemma/module)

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
  Qwen4Profile.
  GemmaBase.
  Gemma4Profile.
  register-model-arch!
  register-model-proto!
  register-model-json-file!
  registered-model-arches
  open-model-session
  model-session-close!
  model-session-reset!
  model-session-vocab-size
  model-session-op-count
  model-session-arch
  model-session-graph
  model-session-eos-ids
  model-session-mtp-draft-fn
  model-session-mtp-advance!
  model-session-ranked-shortlist-core
  model-session-next-input-tok
  model-session-last-prompt-ids
  model-session-decode-token->utf8!
  model-session-begin-chat!
  model-session-next-piece!)
