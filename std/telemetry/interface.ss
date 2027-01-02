;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Telemetry`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Telemetry
        (import: "types.ss")
        (import: "objects.ss"))

(.def Telemetry
  identity: 'telemetry
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.still-slab-telemetry
          kontinuum.cap.clos-policy-append-collectors
          kontinuum.cap.delimited-capability-telemetry)
  core:
  (.o admissions: (.o)
      scope-contract: StdTelemetryScopeType
      exports:
      (.o prototypes: (.o collector-base: impl.TelemetryCollectorBase.
                          counter-mixin: impl.CounterTelemetryMixin.
                          latency-mixin: impl.LatencyTelemetryMixin.
                          serving-plane-mixin: impl.ServingPlaneTelemetryMixin.
                          metric-slot-schema: impl.MetricSlotSchema.)
          generics: (.o telemetry-collect: impl.telemetry-collect
                        telemetry-prometheus-lines: impl.telemetry-prometheus-lines)
          sink: (.o make: impl.make-still-telemetry-sink
                    register-slot!: impl.telemetry-sink-register-slot!
                    slot-index: impl.telemetry-sink-slot-index
                    record-slot!: impl.telemetry-sink-record-slot!
                    record-sample!: impl.telemetry-sink-record-sample!
                    read-slot: impl.telemetry-sink-read-slot
                    reset!: impl.telemetry-sink-reset!
                    snapshot: impl.telemetry-sink-snapshot
                    snapshot->alist: impl.telemetry-sink-snapshot->alist
                    prometheus-lines: impl.telemetry-sink-prometheus-lines)))
  features: (.o))
