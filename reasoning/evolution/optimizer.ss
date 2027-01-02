;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single Unified Public Facade for `Reasoning.evolution` Feature `(+optimizer)`
;;; (`reasoning/evolution/optimizer.ss`).
;;;
;;; Converges `types`, `causal-context`, `objects`, `wave-runner`, and
;;; `superwave-mixin` behind ONE clean import:
;;;   `(import :tao3k/kontinuum/reasoning/evolution/optimizer)`

(import "./features/optimizer/turn-telemetry.ss"
        "./features/optimizer/objects.ss"
        "./features/optimizer/silicon-law-transfer.ss"
        "./features/optimizer/constraint-revision.ss"
        "./features/optimizer/graph-loop-confirmation.ss"
        "./features/optimizer/graph-loop-projection.ss"
        "./features/optimizer/wave-runner.ss"
        "./features/optimizer/superwave-mixin.ss")

(export
  (import: "./features/optimizer/turn-telemetry.ss")
  (import: "./features/optimizer/objects.ss")
  (import: "./features/optimizer/silicon-law-transfer.ss")
  (import: "./features/optimizer/constraint-revision.ss")
  (import: "./features/optimizer/graph-loop-confirmation.ss")
  (import: "./features/optimizer/graph-loop-projection.ss")
  (import: "./features/optimizer/wave-runner.ss")
  (import: "./features/optimizer/superwave-mixin.ss"))
