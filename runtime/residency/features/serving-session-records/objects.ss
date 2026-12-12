;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +serving-session-records)`.

(import (only-in :clan/poo/object .o object?)
        "./prefix-spines.ss")

(export ResidencyServingSessionRecordsExports
        EnableResidencyServingSessionRecords)

(def ResidencyServingSessionRecordsExports
  (.o (feature := 'residency-serving-session-records)
      (implementation := 'residency-lockfree-serving-session-records-and-prefix-spines)
      (library := 'tao3k/kontinuum/runtime/residency/features/serving-session-records/interface)
      (serving-session-records-iface := (make-serving-session-records-iface))
      (shared-prefix-len := shared-prefix-len)
      (subvector-prefix := subvector-prefix)
      (req-egress-stats := req-egress-stats)
      (req-egress-telemetry-snapshot := req-egress-telemetry-snapshot)
      (server-ingress-telemetry-snapshot := server-ingress-telemetry-snapshot)
      (req-lifecycle-telemetry-snapshot := req-lifecycle-telemetry-snapshot)
      (serve-records-telemetry-snapshot := serve-records-telemetry-snapshot)
      (server-shutting-down? := server-shutting-down?)
      (reset-server-shutdown! := reset-server-shutdown!)
      (prefix-stratum-publish-tokens := prefix-stratum-publish-tokens)))

(def (EnableResidencyServingSessionRecords (inherited :~ object?))
  (.o (:: self inherited)
      (serving-session-records := ResidencyServingSessionRecordsExports)))
