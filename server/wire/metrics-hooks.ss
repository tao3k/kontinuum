;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Neutral bottom wire telemetry & health provider hooks
;;; (`server/wire/metrics-hooks.ss`).
;;; ZERO sibling `server/*` imports — breaks `scheduler-plane` / `actor-protocol`
;;; back-edges into `server/http-plane`.

(import (only-in :clan/poo/object .def)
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

(def %ensemble-health-provider (box #f))
(def %decision-head-telemetry-provider (box #f))

(def (register-ensemble-health-provider! fn)
  => :void
  (set-box! %ensemble-health-provider fn)
  (void))

(def (register-decision-head-telemetry-provider! fn)
  => :void
  (set-box! %decision-head-telemetry-provider fn)
  (void))

(def (current-decision-head-telemetry-payload)
  (let ((fn (unbox %decision-head-telemetry-provider)))
    (if (procedure? fn)
      (fn)
      (hash ("mounted" #f)))))

(def (current-ensemble-health-payload)
  (let ((fn (unbox %ensemble-health-provider)))
    (if (procedure? fn)
      (fn)
      (hash ("enabled" #f)))))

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
