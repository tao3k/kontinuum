;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +residency-wave-guard)`.

(import (only-in :clan/poo/object .o object?)
        "./guard.ss")

(export ResidencyWaveGuardExports
        EnableResidencyWaveGuard)

(def ResidencyWaveGuardExports
  (.o (feature := 'residency-wave-guard)
      (implementation := 'residency-raii-wave-guard-and-desktop-pacer)
      (library := 'tao3k/kontinuum/runtime/residency/features/residency-wave-guard/interface)
      (residency-wave-guard-iface := (make-residency-wave-guard-iface))
      (telemetry-collector := ResidencyWaveGuardCollector.)
      (residency-wave-guard-compute-budget := residency-wave-guard-compute-budget)
      (residency-wave-guard-snapshot-budget := residency-wave-guard-snapshot-budget)
      (residency-wave-guard-execute! := residency-wave-guard-execute!)
      (residency-wave-guard-metrics := residency-wave-guard-metrics)
      (reset-residency-wave-guard-metrics! := reset-residency-wave-guard-metrics!)))

(def (EnableResidencyWaveGuard (inherited :~ object?))
  (.o (:: self inherited)
      (residency-wave-guard := ResidencyWaveGuardExports)))
