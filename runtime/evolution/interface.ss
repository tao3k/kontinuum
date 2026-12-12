;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Runtime.evolution`
;;; (thin hardware-actuation bridge docked from `Reasoning.evolution`).
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SelfEvolution)

(.def SelfEvolution
  identity: 'evolution
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.evolution-runtime-bridge
          kontinuum.cap.isolated-metal-eval)
  core:
  (.o admissions: (.o)
      scope-contract: SelfEvolutionScopeType
      exports:
      (export-impl-slots impl.
        make-live-evolution-engine
        admissible-evolution-routes
        run-isolated-metal-eval
        evolution-engine-epoch-snapshot
        evolution-engine-reset-worker!
        evolution-engine-admit!))
  features: '(probationary-distiller))
