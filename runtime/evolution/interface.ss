;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Runtime.evolution`
;;; (thin hardware-actuation bridge docked from `Reasoning.evolution` +
;;; Turn-Quiescent Epoch Operator Catalog Hot-Swap).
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
          kontinuum.cap.isolated-metal-eval
          kontinuum.cap.quiescent-epoch-catalog-hotswap)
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
        evolution-engine-admit!
        make-quiescent-catalog-coordinator
        quiescent-coord-active-snapshot
        quiescent-coord-active-machine
        quiescent-coord-quiescent?
        quiescent-coord-open-turn!
        quiescent-coord-stage-tool!
        quiescent-coord-close-think!
        quiescent-coord-close-turn!
        with-quiescent-serving-turn
        quiescent-coord-stage-or-commit!
        quiescent-coord-rollback!
        quiescent-coord-telemetry))
  features: '(probationary-distiller))
