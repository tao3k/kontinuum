;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Declarative Gemma Family ModelGraphContract Prototypes
;;; (`models/gemma/profiles.ss`).
;;;
;;; Zero runtime/compiler imports so `MachinePlatform` loading windows can
;;; compose and validate Gemma model prototypes cleanly in Layer 2/3 without
;;; circular dependencies.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/model-graph-contract)

(export GemmaBase.
        Gemma4Profile.)

(.def (GemmaBase. @ [ModelGraphBase.])
  family:           "gemma"
  embed-scale-mode: "sqrt-h"
  tie-lm-head:      #t
  spm-clean:        #t)

(def Gemma4Json (json-proto ModelGraphContract "./gemma4.json"))
(.def (Gemma4Profile. @ [Gemma4Json GemmaBase.]))
