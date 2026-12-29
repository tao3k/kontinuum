;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu aggregate role for `Kernel.tile-crucible` (`kernel/tile-crucible/objects.ss`).

(import "./formal-cas.ss"
        "./crucible.ss"
        "./macros.ss"
        "./crystallize.ss"
        "./wave-boundary.ss"
        "./wave-schedule-solver.ss"
        "./kda-stability-and-replay-gate.ss"
        "./llm-feedback.ss"
        "./hardware-timing.ss"
        "./wave-timing.ss"
        "./residency-tier-timing.ss"
        "./platform-adaptation.ss"
        "./presets.ss"
        "./hardware-calibration.ss"
        "./catalog-persistence.ss"
        "./s-tile-lang-operator-specs.ss"
        "./s-tile-lang-metal-coupled-spec.ss"
        "./s-tile-lang-superwave-specs.ss"
        "./s-tile-lang-joint-arena-spec.ss"
        "./s-tile-lang-crystallize.ss"
        "./s-tile-lang-champion-registry.ss"
        "./s-tile-lang-champion-hotbind.ss"
        "./parallel-silicon-wave.ss")

(export
  (import: "./formal-cas.ss")
  (import: "./crucible.ss")
  (import: "./macros.ss")
  (import: "./crystallize.ss")
  (import: "./wave-boundary.ss")
  (import: "./wave-schedule-solver.ss")
  (import: "./kda-stability-and-replay-gate.ss")
  (import: "./llm-feedback.ss")
  (import: "./hardware-timing.ss")
  (import: "./wave-timing.ss")
  (import: "./residency-tier-timing.ss")
  (import: "./platform-adaptation.ss")
  (import: "./presets.ss")
  (import: "./hardware-calibration.ss")
  (import: "./catalog-persistence.ss")
  (import: "./s-tile-lang-operator-specs.ss")
  (import: "./s-tile-lang-metal-coupled-spec.ss")
  (import: "./s-tile-lang-superwave-specs.ss")
  (import: "./s-tile-lang-joint-arena-spec.ss")
  (import: "./s-tile-lang-crystallize.ss")
  (import: "./s-tile-lang-champion-registry.ss")
  (import: "./s-tile-lang-champion-hotbind.ss")
  (import: "./parallel-silicon-wave.ss"))
