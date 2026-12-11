;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Qwen Family Top-Level Model Module (`models/qwen/module.ss`).
;;;   ONE unified family directory for all Qwen generations (`qwen2`, `qwen3`,
;;;   `qwen4` and any future `qwenN`): each generation is an L1 JSON profile
;;;   decoded through `ModelGraphContract` via `json-proto` and composed over
;;;   `QwenBase.` via standard POO prototype inheritance.

(import "./profiles.ss"
        :tao3k/kontinuum/models/mtl-graph/compiler)

(export (import: "./profiles.ss"))

(register-model-proto! Qwen2Profile.)
(register-model-proto! Qwen3Profile.)
(register-model-proto! Qwen35Profile.)
(register-model-proto! Qwen4Profile.)
