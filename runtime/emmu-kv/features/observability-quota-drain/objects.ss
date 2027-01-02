;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +observability-quota-drain)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain)

(export EmmuObservabilityQuotaDrainExports
        EnableEmmuObservabilityQuotaDrain)

(def EmmuObservabilityQuotaDrainExports
  (.o (feature := 'observability-quota-drain)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/observability-quota-drain/interface)
      (observability-quota-drain-caps := observability-quota-drain-caps)
      (emmu-has-observability-quota-drain? := emmu-has-observability-quota-drain?)
      (make-observability-quota-controller := make-observability-quota-controller)
      (configure-tenant-quota-limits! := configure-tenant-quota-limits!)
      (install-emmu-signal-handlers! := install-emmu-signal-handlers!)
      (restore-emmu-signal-handlers! := restore-emmu-signal-handlers!)
      (poll-emmu-signal-state := poll-emmu-signal-state)
      (emmu-signal-count := emmu-signal-count)
      (reset-emmu-signal-latch! := reset-emmu-signal-latch!)
      (raise-emmu-self-signal! := raise-emmu-self-signal!)
      (evaluate-emmu-probes := evaluate-emmu-probes)
      (admit-tenant-silicon-quota! := admit-tenant-silicon-quota!)
      (release-tenant-silicon-quota! := release-tenant-silicon-quota!)
      (trigger-signal-auto-drain! := trigger-signal-auto-drain!)
      (render-emmu-prometheus-metrics := render-emmu-prometheus-metrics)
      (observability-quota-telemetry := observability-quota-telemetry)))

(def (EnableEmmuObservabilityQuotaDrain (inherited :~ object?))
  (.o (:: self inherited)
      (observability-quota-drain := EmmuObservabilityQuotaDrainExports)))
