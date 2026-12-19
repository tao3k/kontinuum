;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export ToolEffectAndCausalHandoffFeatureScopeType)

(def ToolEffectAndCausalHandoffFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/tool-effect-and-causal-handoff-feature-scope
    'tool-effect-and-causal-handoff
    'tool-effect-and-causal-handoff
    'immortal-still-tool-effect-ledger-and-causal-handoff-firewall
    required-export-slot: 'ToolEffectAndHandoffEngine.))
