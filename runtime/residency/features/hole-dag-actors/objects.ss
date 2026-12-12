;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +hole-dag-actors)`.

(import (only-in :clan/poo/object .o object?)
        "./effects.ss"
        "./turn-exec.ss"
        "./actor.ss")

(export ResidencyHoleDagActorsExports
        EnableResidencyHoleDagActors)

(def ResidencyHoleDagActorsExports
  (.o (feature := 'residency-hole-dag-actors)
      (implementation := 'residency-mcone-hole-dag-actor-effect-kernel)
      (library := 'tao3k/kontinuum/runtime/residency/features/hole-dag-actors/interface)
      (hole-dag-actors-iface := (make-hole-dag-actors-iface))
      (reset-hole-dag-effects-metrics! := reset-hole-dag-effects-metrics!)
      (hole-dag-effects-metrics := hole-dag-effects-metrics)
      (reset-mcone-actor-telemetry! := reset-mcone-actor-telemetry!)
      (mcone-actor-telemetry-snapshot := mcone-actor-telemetry-snapshot)
      (start-mcone-hole-supervisor! := start-mcone-hole-supervisor!)
      (mcone-hole-supervisor-closed? := mcone-hole-supervisor-closed?)
      (mcone-hole-supervisor-stats := mcone-hole-supervisor-stats)
      (serve-mcone-turn-via-actor! := serve-mcone-turn-via-actor!)
      (stop-mcone-hole-supervisor! := stop-mcone-hole-supervisor!)))

(def (EnableResidencyHoleDagActors (inherited :~ object?))
  (.o (:: self inherited)
      (hole-dag-actors := ResidencyHoleDagActorsExports)))
