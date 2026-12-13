;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +residency-wave-guard)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ResidencyWaveGuardIface)
  ResidencyWaveGuardFeatureContract)

(interface ResidencyWaveGuardIface
  (snapshot-budget)
  (live-horizon-state)
  (floor-governor)
  (circuit-breaker)
  (track-switcher)
  (track-id)
  (last-wave-us)
  (metrics)
  (metrics-hash)
  (reset-metrics!))

(def ResidencyWaveGuardFeatureContract
  (make-feature-scope-contract
    'residency/residency-wave-guard-feature
    'residency-wave-guard
    'residency-wave-guard
    'residency-raii-wave-guard-and-desktop-pacer
    required-export-slot: 'residency-wave-guard-iface))
