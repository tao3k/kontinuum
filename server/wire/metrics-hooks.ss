;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Neutral bottom wire telemetry & health provider hooks
;;; (`server/wire/metrics-hooks.ss`).
;;; ZERO sibling `server/*` imports — breaks `scheduler-plane` / `actor-protocol`
;;; back-edges into `server/http-plane`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/serving-telemetry-provider-capability
                 make-ensemble-health-provider-capability
                 register-ensemble-health-provider-capability!
                 unregister-ensemble-health-provider-capability!
                 query-ensemble-health-payload
                 make-decision-head-telemetry-provider-capability
                 register-decision-head-telemetry-provider-capability!
                 unregister-decision-head-telemetry-provider-capability!
                 query-decision-head-telemetry-payload)
        :tao3k/kontinuum/std/telemetry/objects)

(export
  AscentSchedulerTelemetryCollector.
  record-ascent-admission-stats!
  ascent-scheduler-metrics
  register-ensemble-health-provider!
  current-ensemble-health-payload
  register-decision-head-telemetry-provider!
  current-decision-head-telemetry-payload)

;; Compiled 128B cache-line-isolated `still` telemetry sink replacing loose atomic boxes.
(def %ascent-telemetry-sink
  (make-still-telemetry-sink 4 '(ascent-admission-passes ascent-plas-reorders ascent-sla-urgent-admits)))
(def +ascent-slot-passes+   (telemetry-sink-slot-index %ascent-telemetry-sink 'ascent-admission-passes))
(def +ascent-slot-reorders+ (telemetry-sink-slot-index %ascent-telemetry-sink 'ascent-plas-reorders))
(def +ascent-slot-urgent+   (telemetry-sink-slot-index %ascent-telemetry-sink 'ascent-sla-urgent-admits))

(.def (AscentSchedulerTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name: 'ascent-scheduler-telemetry
  implementation-name: 'still-slab-ascent-scheduler-collector
  telemetry-sink: %ascent-telemetry-sink)

(def (register-ensemble-health-provider! fn)
  => :void
  (cond
    ((not fn)
     (unregister-ensemble-health-provider-capability!))
    ((procedure? fn)
     (register-ensemble-health-provider-capability!
       (make-ensemble-health-provider-capability 'server.ensemble-health fn))
     (void))
    (else
     (error "register-ensemble-health-provider!: expected procedure or #f" fn))))

(def (register-decision-head-telemetry-provider! fn)
  => :void
  (cond
    ((not fn)
     (unregister-decision-head-telemetry-provider-capability!))
    ((procedure? fn)
     (register-decision-head-telemetry-provider-capability!
       (make-decision-head-telemetry-provider-capability 'server.decision-head-telemetry fn))
     (void))
    (else
     (error "register-decision-head-telemetry-provider!: expected procedure or #f" fn))))

(def (current-decision-head-telemetry-payload)
  (query-decision-head-telemetry-payload))

(def (current-ensemble-health-payload)
  (query-ensemble-health-payload))

(def (record-ascent-admission-stats! (reordered : :fixnum) (urgent : :fixnum))
  => :void
  (telemetry-sink-record-slot! %ascent-telemetry-sink +ascent-slot-passes+ 1)
  (when (fx> reordered 0)
    (telemetry-sink-record-slot! %ascent-telemetry-sink +ascent-slot-reorders+ reordered))
  (when (fx> urgent 0)
    (telemetry-sink-record-slot! %ascent-telemetry-sink +ascent-slot-urgent+ urgent))
  (void))

(def (ascent-scheduler-metrics)
  (let-values (((_cp passes _mp _lp)   (telemetry-sink-read-slot %ascent-telemetry-sink +ascent-slot-passes+))
               ((_cr reorders _mr _lr) (telemetry-sink-read-slot %ascent-telemetry-sink +ascent-slot-reorders+))
               ((_cu urgent _mu _lu)   (telemetry-sink-read-slot %ascent-telemetry-sink +ascent-slot-urgent+)))
    (hash ("policy" "plas_sla_aging")
          ("admission_passes" (fxmax 0 passes))
          ("plas_reorders" (fxmax 0 reorders))
          ("sla_urgent_admissions" (fxmax 0 urgent)))))
