;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Qwen Family Top-Level Model Module (`models/qwen/module.ss`).
;;;   ONE unified family directory for all Qwen generations (`qwen2`, `qwen3`,
;;;   `qwen4` and any future `qwenN`): each generation is an L1 JSON profile
;;;   decoded through `ModelGraphContract` via `json-proto` and composed over
;;;   `QwenBase.` via standard POO prototype inheritance.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/models/mtl-graph/contract
        :tao3k/kontinuum/models/mtl-graph/compiler)

(export QwenBase.
        Qwen2Profile.
        Qwen3Profile.
        Qwen35Profile.
        Qwen4Profile.)

(.def (QwenBase. @ [ModelGraphBase.])
  family:           "qwen"
  embed-scale-mode: "none"
  spm-clean:        #f)

(def Qwen2Json (json-proto ModelGraphContract "./qwen2.json"))
(.def (Qwen2Profile. @ [Qwen2Json QwenBase.]))

(def Qwen3Json (json-proto ModelGraphContract "./qwen3.json"))
(.def (Qwen3Profile. @ [Qwen3Json QwenBase.]))

(def Qwen35Json (json-proto ModelGraphContract "./qwen35.json"))
(.def (Qwen35Profile. @ [Qwen35Json QwenBase.]))

(def Qwen4Json (json-proto ModelGraphContract "./qwen4.json"))
(.def (Qwen4Profile. @ [Qwen4Json QwenBase.]))

(register-model-proto! Qwen2Profile.)
(register-model-proto! Qwen3Profile.)
(register-model-proto! Qwen35Profile.)
(register-model-proto! Qwen4Profile.)
