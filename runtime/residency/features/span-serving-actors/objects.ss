;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +span-serving-actors)`.

(import (only-in :clan/poo/object .o object?)
        "./effects.ss"
        "./turn-exec.ss"
        "./actor.ss")

(export ResidencySpanServingActorsExports
        EnableResidencySpanServingActors)

(def ResidencySpanServingActorsExports
  (.o (feature := 'residency-span-serving-actors)
      (implementation := 'residency-span-first-actor-effect-serving-kernel)
      (library := 'tao3k/kontinuum/runtime/residency/features/span-serving-actors/interface)
      (span-serving-actors-iface := (make-span-serving-actors-iface))
      (reset-serving-effects-metrics! := reset-serving-effects-metrics!)
      (serving-effects-metrics := serving-effects-metrics)
      (evaluate-entropy-gate := evaluate-entropy-gate)
      (reset-span-kernel-telemetry! := reset-span-kernel-telemetry!)
      (span-kernel-telemetry-snapshot := span-kernel-telemetry-snapshot)
      (start-span-kernel-supervisor! := start-span-kernel-supervisor!)
      (span-kernel-supervisor-stats := span-kernel-supervisor-stats)
      (serve-span-turn-via-actor! := serve-span-turn-via-actor!)
      (stop-span-kernel-supervisor! := stop-span-kernel-supervisor!)))

(def (EnableResidencySpanServingActors (inherited :~ object?))
  (.o (:: self inherited)
      (span-serving-actors := ResidencySpanServingActorsExports)))
