;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Declarative Qwen Family ModelGraphContract Prototypes
;;; (`models/qwen/profiles.ss`).
;;;
;;; Zero runtime/compiler imports so `MachinePlatform` loading windows can
;;; compose and validate Qwen model prototypes cleanly in Layer 2/3 without
;;; circular dependencies.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/model-graph-contract)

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
