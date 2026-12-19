;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +bitplane-fastweight-actors)`.

(import (only-in :clan/poo/object .o object?)
        "./effects.ss"
        "./turn-exec.ss"
        "./actor.ss")

(export ResidencyBitplaneFastweightActorsExports
        EnableResidencyBitplaneFastweightActors)

(def ResidencyBitplaneFastweightActorsExports
  (.o (feature := 'residency-bitplane-fastweight-actors)
      (implementation := 'residency-bitplane-fastweight-actor-effect-kernel)
      (library := 'tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/interface)
      (bitplane-fastweight-actors-iface := (make-bitplane-fastweight-actors-iface))
      (reset-bitplane-fw-effects-metrics! := reset-bitplane-fw-effects-metrics!)
      (bitplane-fw-effects-metrics := bitplane-fw-effects-metrics)
      (reset-bitplane-fw-actor-telemetry! := reset-bitplane-fw-actor-telemetry!)
      (bitplane-fw-actor-telemetry-snapshot := bitplane-fw-actor-telemetry-snapshot)
      (start-bitplane-fw-kernel-supervisor! := start-bitplane-fw-kernel-supervisor!)
      (bitplane-fw-kernel-supervisor-closed? := bitplane-fw-kernel-supervisor-closed?)
      (bitplane-fw-kernel-supervisor-stats := bitplane-fw-kernel-supervisor-stats)
      (bitplane-fastweight-supervisor-obs-count := bitplane-fastweight-supervisor-obs-count)
      (bitplane-fw-supervisor-match-fastweight := bitplane-fw-supervisor-match-fastweight)
      (serve-bitplane-fw-turn-via-actor! := serve-bitplane-fw-turn-via-actor!)
      (stop-bitplane-fw-kernel-supervisor! := stop-bitplane-fw-kernel-supervisor!)))

(def (EnableResidencyBitplaneFastweightActors (inherited :~ object?))
  (.o (:: self inherited)
      (bitplane-fastweight-actors := ResidencyBitplaneFastweightActorsExports)))
