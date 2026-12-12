;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../tool-effect-and-causal-handoff.ss")

(export tool-effect-and-causal-handoff-feature EnableToolEffectAndCausalHandoff)

(.def tool-effect-and-causal-handoff-feature
  feature: 'tool-effect-and-causal-handoff
  implementation: 'immortal-still-tool-effect-ledger-and-causal-handoff-firewall
  (ToolEffectLedger. := ToolEffectLedger.)
  (CausalHandoffFirewall. := CausalHandoffFirewall.)
  (ToolEffectAndHandoffEngine. := ToolEffectAndHandoffEngine.)
  (tool-effect-ledger-create := tool-effect-ledger-create)
  (tool-effect-ledger-stage! := tool-effect-ledger-stage!)
  (tool-effect-ledger-abort-staging! := tool-effect-ledger-abort-staging!)
  (tool-effect-ledger-commit-winner! := tool-effect-ledger-commit-winner!)
  (tool-effect-ledger-retry-idempotent! := tool-effect-ledger-retry-idempotent!)
  (tool-effect-ledger-guarded-rewind-compensate! := tool-effect-ledger-guarded-rewind-compensate!)
  (tool-effect-ledger-crash-resume! := tool-effect-ledger-crash-resume!)
  (tool-effect-ledger-safe? := tool-effect-ledger-safe?)
  (causal-handoff-create := causal-handoff-create)
  (causal-handoff-make-envelope := causal-handoff-make-envelope)
  (causal-handoff-emit-envelope := causal-handoff-emit-envelope)
  (causal-handoff-admit-envelope! := causal-handoff-admit-envelope!)
  (causal-handoff-admit-fields! := causal-handoff-admit-fields!)
  (causal-handoff-world-shift! := causal-handoff-world-shift!)
  (causal-handoff-surgical-reverify! := causal-handoff-surgical-reverify!)
  (causal-handoff-safe? := causal-handoff-safe?))

(def (EnableToolEffectAndCausalHandoff (inherited :~ object?))
  (.o (:: self inherited)
      (tool-effect-and-causal-handoff := tool-effect-and-causal-handoff-feature)))
