;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu `objects` role for `Reasoning.evolution` (core bindings for
;;; `ReasoningEvolutionScopeType`; package module inventory lives in `build.ss`).
(import (only-in "engine.ss"
                 create-evolution-engine
                 admissible-evolution-routes
                 evolution-engine-epoch-snapshot
                 evolution-engine-reset-worker!
                 evolution-engine-admit!
                 default-noop-evolution-hw-actuator)
        "./features/optimizer/objects.ss"
        "./features/optimizer/wave-runner.ss"
        "./features/optimizer/superwave-mixin.ss")
(export create-evolution-engine
        admissible-evolution-routes
        evolution-engine-epoch-snapshot
        evolution-engine-reset-worker!
        evolution-engine-admit!
        default-noop-evolution-hw-actuator
        (import: "./features/optimizer/objects.ss")
        (import: "./features/optimizer/wave-runner.ss")
        (import: "./features/optimizer/superwave-mixin.ss"))
