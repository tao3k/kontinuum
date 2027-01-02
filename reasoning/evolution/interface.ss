;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Reasoning.evolution`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export SelfEvolution (import: "types.ss") (import: "objects.ss"))

(.def SelfEvolution
  identity: 'evolution
  tags: '(kontinuum
          kontinuum.layer.reasoning
          kontinuum.cap.self-evolution
          kontinuum.cap.four-plane-live-evolution
          kontinuum.cap.reasoning-sync-governor)
  core:
  (.o admissions: (.o)
      scope-contract: ReasoningEvolutionScopeType
      exports:
      (export-impl-slots impl.
        create-evolution-engine
        admissible-evolution-routes
        evolution-engine-epoch-snapshot
        evolution-engine-reset-worker!
        evolution-engine-admit!))
  features: '(reasoning-sync-governor event-driven-wire-guard causal-anti-collapse optimizer))
