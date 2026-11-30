;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Modules.self-evolution`.
(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SelfEvolution)

(.def SelfEvolution
  identity: 'evolution
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.self-evolution
          kontinuum.cap.four-plane-live-evolution
          kontinuum.cap.isolated-metal-eval)
  core:
  (.o admissions: (.o)
      scope-contract: SelfEvolutionScopeType
      exports:
      (.o make-live-evolution-engine: impl.make-live-evolution-engine
          admissible-evolution-routes: impl.admissible-evolution-routes
          run-isolated-metal-eval: impl.run-isolated-metal-eval
          evolution-engine-epoch-snapshot: impl.evolution-engine-epoch-snapshot
          evolution-engine-reset-worker!: impl.evolution-engine-reset-worker!
          evolution-engine-admit!: impl.evolution-engine-admit!))
  features: (.o))
