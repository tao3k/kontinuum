;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +span-serving-actors)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SpanServingActorsIface)
  ResidencySpanServingActorsFeatureContract)

(interface SpanServingActorsIface
  (reset-effects-metrics!)
  (effects-metrics)
  (evaluate-entropy-gate req)
  (reset-actor-telemetry!)
  (actor-telemetry-snapshot)
  (start-supervisor!)
  (supervisor-stats sup)
  (serve-turn! sup treq timeout-s)
  (stop-supervisor! sup))

(def ResidencySpanServingActorsFeatureContract
  (make-feature-scope-contract
    'residency/span-serving-actors-feature
    'span-serving-actors
    'residency-span-serving-actors
    'residency-span-first-actor-effect-serving-kernel
    required-export-slot: 'span-serving-actors-iface))
