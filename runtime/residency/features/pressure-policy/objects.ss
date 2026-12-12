;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +pressure-policy)`.

(import (only-in :clan/poo/object .o object?)
        "./policy.ss")

(export ResidencyPressurePolicyExports
        EnableResidencyPressurePolicy)

(def ResidencyPressurePolicyExports
  (.o (feature := 'residency-pressure-policy)
      (implementation := 'residency-host-vm-pressure-rss-oom-and-tdp-qos-effect-policy)
      (library := 'tao3k/kontinuum/runtime/residency/features/pressure-policy/interface)
      (pressure-policy-iface := (make-pressure-policy-iface))
      (os-avail-pct->emmu-pressure := os-avail-pct->emmu-pressure)
      (hw-memory-sample->emmu-pressure := hw-memory-sample->emmu-pressure)
      (sample-live-host-os-vm-pressure := sample-live-host-os-vm-pressure)
      (sample-process-rss-oom-budget := sample-process-rss-oom-budget)
      (evaluate-live-ram-adapter-admission := evaluate-live-ram-adapter-admission)
      (evaluate-adapter-oom-rss-admission := evaluate-adapter-oom-rss-admission)
      (select-policy-wave-tdp-qos-tier := select-policy-wave-tdp-qos-tier)
      (select-zerocopy-moe-pressure-mode := select-zerocopy-moe-pressure-mode)))

(def (EnableResidencyPressurePolicy (inherited :~ object?))
  (.o (:: self inherited)
      (pressure-policy := ResidencyPressurePolicyExports)))
