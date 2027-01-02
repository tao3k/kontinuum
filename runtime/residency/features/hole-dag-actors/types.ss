;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +hole-dag-actors)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out HoleDagActorsIface)
  ResidencyHoleDagActorsFeatureContract)

(interface HoleDagActorsIface
  (reset-effects-metrics!)
  (effects-metrics)
  (reset-actor-telemetry!)
  (actor-telemetry-snapshot)
  (start-supervisor! uma-mib vsync-us)
  (supervisor-closed? sup)
  (supervisor-stats sup)
  (serve-turn! sup treq timeout-s)
  (stop-supervisor! sup))

(def ResidencyHoleDagActorsFeatureContract
  (make-feature-scope-contract
    'residency/hole-dag-actors-feature
    'hole-dag-actors
    'residency-hole-dag-actors
    'residency-mcone-hole-dag-actor-effect-kernel
    required-export-slot: 'hole-dag-actors-iface))
