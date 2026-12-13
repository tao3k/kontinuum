;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature mount for `(residency +residency-guard)`.
;;; Pure Plane-2 headroom policy lives in `:tao3k/kontinuum/runtime/substrate-bridge/residency-headroom`.

(import :clan/poo/object
        :tao3k/kontinuum/runtime/substrate-bridge/residency-headroom)

(export (import: :tao3k/kontinuum/runtime/substrate-bridge/residency-headroom)
        ResidencyGuardExports
        EnableResidencyGuard)

(def ResidencyGuardExports
  (.o (feature := 'residency-guard)
      (implementation := 'platform-adaptive-residency-and-os-headroom-guardrail)
      (library := 'tao3k/kontinuum/runtime/residency/features/residency-guard/interface)
      (make-platform-headroom-policy := make-platform-headroom-policy)
      (make-residency-guard-state := make-residency-guard-state)
      (evaluate-residency-admission := evaluate-residency-admission)
      (admit-model-residency := admit-model-residency)
      (release-model-residency := release-model-residency)
      (select-tdp-paced-qos-tier := select-tdp-paced-qos-tier)
      (live-available-ram-admit? := live-available-ram-admit?)))

(def (EnableResidencyGuard (inherited :~ object?))
  (.o (:: self inherited)
      (residency-guard := ResidencyGuardExports)))
