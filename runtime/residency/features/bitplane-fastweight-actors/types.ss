;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +bitplane-fastweight-actors)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out BitplaneFastweightActorsIface)
  ResidencyBitplaneFastweightActorsFeatureContract)

(interface BitplaneFastweightActorsIface
  (reset-effects-metrics!)
  (effects-metrics)
  (reset-actor-telemetry!)
  (actor-telemetry-snapshot)
  (start-supervisor! backbone mcone-sup)
  (supervisor-closed? sup)
  (supervisor-stats sup)
  (supervisor-obs-count sup)
  (match-fastweight sup prompt-str regime-sym)
  (serve-turn! sup treq timeout-s)
  (stop-supervisor! sup))

(def ResidencyBitplaneFastweightActorsFeatureContract
  (make-feature-scope-contract
    'residency/bitplane-fastweight-actors-feature
    'bitplane-fastweight-actors
    'residency-bitplane-fastweight-actors
    'residency-bitplane-fastweight-actor-effect-kernel
    required-export-slot: 'bitplane-fastweight-actors-iface))
