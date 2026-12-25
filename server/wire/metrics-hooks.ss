;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Neutral bottom wire telemetry & health provider hooks
;;; (`server/wire/metrics-hooks.ss`).
;;; ZERO sibling `server/*` imports — breaks `scheduler-plane` / `actor-protocol`
;;; back-edges into `server/http-plane`.

(import (only-in :clan/poo/object .def .@ force-object)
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
  +ascent-scheduler-policy-id+
  AscentSchedulerTelemetryCollector.
  ascent-telemetry-slot-known?
  ascent-telemetry-slot-index
  ascent-scheduler-metrics-valid?
  ascent-metrics-hooks-sealed?
  record-ascent-admission-stats!
  ascent-scheduler-metrics
  register-ensemble-health-provider!
  current-ensemble-health-payload
  register-decision-head-telemetry-provider!
  current-decision-head-telemetry-payload)

(declare (block) (standard-bindings) (extended-bindings))

(def +ascent-scheduler-policy-id+ "plas_sla_aging")

;; Compiled 128B cache-line-isolated `still` telemetry sink replacing loose atomic boxes.
(def %ascent-telemetry-sink
  (make-still-telemetry-sink 4 '(ascent-admission-passes ascent-plas-reorders ascent-sla-urgent-admits)))
(def +ascent-slot-passes+   (telemetry-sink-slot-index %ascent-telemetry-sink 'ascent-admission-passes))
(def +ascent-slot-reorders+ (telemetry-sink-slot-index %ascent-telemetry-sink 'ascent-plas-reorders))
(def +ascent-slot-urgent+   (telemetry-sink-slot-index %ascent-telemetry-sink 'ascent-sla-urgent-admits))

;; Load-time immutable O(1) `eq?` LUT mapping canonical telemetry slot names to compiled indices.
(def +ascent-telemetry-slot-lut+
  (let ((ht (make-hash-table-eq size: 8)))
    (hash-put! ht 'ascent-admission-passes +ascent-slot-passes+)
    (hash-put! ht 'ascent-plas-reorders    +ascent-slot-reorders+)
    (hash-put! ht 'ascent-sla-urgent-admits +ascent-slot-urgent+)
    ht))

(.def (AscentSchedulerTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name: 'ascent-scheduler-telemetry
  implementation-name: 'still-slab-ascent-scheduler-collector
  telemetry-sink: %ascent-telemetry-sink)

;; Eagerly materialize concrete collector prototype at load time for lock-free multicore reads.
(force-object AscentSchedulerTelemetryCollector.)

(def (ascent-telemetry-slot-known? slot) => :boolean
  (if (and (symbol? slot) (hash-key? +ascent-telemetry-slot-lut+ slot)) #t #f))

(def (ascent-telemetry-slot-index slot) => :fixnum
  (let ((idx (and (symbol? slot) (hash-get +ascent-telemetry-slot-lut+ slot))))
    (:- (if (fixnum? idx)
          idx
          (error "ascent-telemetry-slot-index: unknown telemetry slot" slot))
        :fixnum)))

(def (ascent-scheduler-metrics-valid? m) => :boolean
  (and (hash-table? m)
       (let ((pol (hash-get m "policy"))
             (pas (hash-get m "admission_passes"))
             (reo (hash-get m "plas_reorders"))
             (urg (hash-get m "sla_urgent_admissions")))
         (and (string? pol) (string=? pol +ascent-scheduler-policy-id+)
              (fixnum? pas) (fx>= pas 0)
              (fixnum? reo) (fx>= reo 0)
              (fixnum? urg) (fx>= urg 0)))))

(def (ascent-metrics-hooks-sealed?) => :boolean
  (and (eq? (.@ AscentSchedulerTelemetryCollector. feature-name) 'ascent-scheduler-telemetry)
       (eq? (.@ AscentSchedulerTelemetryCollector. implementation-name)
            'still-slab-ascent-scheduler-collector)
       (eq? (.@ AscentSchedulerTelemetryCollector. telemetry-sink) %ascent-telemetry-sink)
       (fx>= +ascent-slot-passes+ 0)
       (fx>= +ascent-slot-reorders+ 0)
       (fx>= +ascent-slot-urgent+ 0)
       (not (fx= +ascent-slot-passes+ +ascent-slot-reorders+))
       (not (fx= +ascent-slot-passes+ +ascent-slot-urgent+))
       (not (fx= +ascent-slot-reorders+ +ascent-slot-urgent+))
       (fx= (hash-length +ascent-telemetry-slot-lut+) 3)))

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
  (when (or (fx< reordered 0) (fx< urgent 0))
    (error "record-ascent-admission-stats!: negative counter rejected" reordered urgent))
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
    (hash ("policy" +ascent-scheduler-policy-id+)
          ("admission_passes" (fxmax 0 passes))
          ("plas_reorders" (fxmax 0 reorders))
          ("sla_urgent_admissions" (fxmax 0 urgent)))))
