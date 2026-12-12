;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gemma Family Top-Level Model Module (`models/gemma/module.ss`).
;;;   ONE unified family directory for all Gemma generations (`gemma4`, future
;;;   `gemmaN`): each generation is an L1 JSON profile decoded through
;;;   `ModelGraphContract` via `json-proto` and composed over `GemmaBase.` via
;;;   standard POO prototype inheritance.

(import "./profiles.ss"
        :tao3k/kontinuum/models/mtl-graph/compiler)

(export (import: "./profiles.ss"))

(register-model-proto! Gemma4Profile.)
