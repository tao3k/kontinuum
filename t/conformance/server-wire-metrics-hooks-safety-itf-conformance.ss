;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/wire/metrics-hooks.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/wire/metrics-hooks)

(include "conformance-funflow-runner.ss")

(def (%slot-sym code)
  (case code
    ((0) 'ascent-admission-passes)
    ((1) 'ascent-plas-reorders)
    ((2) 'ascent-sla-urgent-admits)
    (else 'unknown-slot)))

(.def (ServerWireMetricsHooksSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-wire-metrics-hooks-safety"
  source-path:          "server/wire/metrics-hooks.ss"
  boundary-probe-id:    "server-wire-metrics-hooks-safety:bounds"
  concurrency-probe-id: "server-wire-metrics-hooks-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed collector & compiled 128B still-slab slot LUT
    (cf-assert-true!  "hooks-sealed" (ascent-metrics-hooks-sealed?))
    (cf-assert-eq!    "policy-id"    +ascent-scheduler-policy-id+ "plas_sla_aging")
    (cf-assert-eq!    "feat-name"    (.@ AscentSchedulerTelemetryCollector. feature-name) 'ascent-scheduler-telemetry)
    (let ((s0 (ascent-telemetry-slot-index 'ascent-admission-passes))
          (s1 (ascent-telemetry-slot-index 'ascent-plas-reorders))
          (s2 (ascent-telemetry-slot-index 'ascent-sla-urgent-admits)))
      (cf-assert-true!  "slot0-known"  (ascent-telemetry-slot-known? 'ascent-admission-passes))
      (cf-assert-true!  "slot1-known"  (ascent-telemetry-slot-known? 'ascent-plas-reorders))
      (cf-assert-true!  "slot2-known"  (ascent-telemetry-slot-known? 'ascent-sla-urgent-admits))
      (cf-assert-true!  "slots-dist"   (and (fx>= s0 0) (fx>= s1 0) (fx>= s2 0)
                                            (not (fx= s0 s1)) (not (fx= s0 s2)) (not (fx= s1 s2))))
      (cf-assert-false! "slot-unk"     (ascent-telemetry-slot-known? 'bogus-slot))
      (cf-assert-false! "slot-str"     (ascent-telemetry-slot-known? "ascent-admission-passes"))
      (cf-assert-true!  "slot-rej-unk" (cf-rejects-error? (lambda () (ascent-telemetry-slot-index 'bogus-slot))))
      (cf-assert-true!  "slot-rej-str" (cf-rejects-error? (lambda () (ascent-telemetry-slot-index "bad")))))

    ;; 2. Monotonic admission counters & fail-closed negative rejection
    (let* ((m0 (ascent-scheduler-metrics))
           (p0 (hash-get m0 "admission_passes"))
           (r0 (hash-get m0 "plas_reorders"))
           (u0 (hash-get m0 "sla_urgent_admissions")))
      (cf-assert-true! "m0-valid"     (ascent-scheduler-metrics-valid? m0))
      (record-ascent-admission-stats! 0 0)
      (record-ascent-admission-stats! 3 2)
      (let ((m1 (ascent-scheduler-metrics)))
        (cf-assert-true! "m1-valid"   (ascent-scheduler-metrics-valid? m1))
        (cf-assert-eq!   "m1-passes"  (hash-get m1 "admission_passes") (fx+ p0 2))
        (cf-assert-eq!   "m1-reord"   (hash-get m1 "plas_reorders") (fx+ r0 3))
        (cf-assert-eq!   "m1-urgent"  (hash-get m1 "sla_urgent_admissions") (fx+ u0 2)))
      (cf-assert-true! "rej-neg-r"    (cf-rejects-error? (lambda () (record-ascent-admission-stats! -1 0))))
      (cf-assert-true! "rej-neg-u"    (cf-rejects-error? (lambda () (record-ascent-admission-stats! 0 -1))))
      (cf-assert-false! "m-bad-type"  (ascent-scheduler-metrics-valid? 'not-a-hash))
      (cf-assert-false! "m-bad-pol"   (ascent-scheduler-metrics-valid?
                                        (hash ("policy" "wrong") ("admission_passes" 0)
                                              ("plas_reorders" 0) ("sla_urgent_admissions" 0))))
      (cf-assert-false! "m-neg-pass"  (ascent-scheduler-metrics-valid?
                                        (hash ("policy" "plas_sla_aging") ("admission_passes" -1)
                                              ("plas_reorders" 0) ("sla_urgent_admissions" 0)))))

    ;; 3. Fail-closed health & decision-head telemetry provider hooks
    (cf-assert-true! "ens-rej-int" (cf-rejects-error? (lambda () (register-ensemble-health-provider! 123))))
    (cf-assert-true! "dh-rej-str"  (cf-rejects-error? (lambda () (register-decision-head-telemetry-provider! "bad"))))
    (register-ensemble-health-provider! (lambda () (hash ("ok" #t) ("plane" "wire"))))
    (let ((ep (current-ensemble-health-payload)))
      (cf-assert-true! "ens-payload" (and (hash-table? ep) (eq? (hash-get ep "ok") #t))))
    (register-ensemble-health-provider! #f)
    (register-decision-head-telemetry-provider! (lambda () (hash ("active" #t) ("count" 1))))
    (let ((dp (current-decision-head-telemetry-payload)))
      (cf-assert-true! "dh-payload" (and (hash-table? dp) (eq? (hash-get dp "active") #t))))
    (register-decision-head-telemetry-provider! #f))

  state-check!:
  (lambda (st _idx)
    (let* ((sc (cf-jint (cf-jref st "slotCode")))
           (rd (cf-jint (cf-jref st "reordersDelta")))
           (ud (cf-jint (cf-jref st "urgentDelta")))
           (hs (cf-jbool (cf-jref st "hooksSealed")))
           (uo (cf-jbool (cf-jref st "unsafeObserved")))
           (sn (%slot-sym sc)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and hs (ascent-metrics-hooks-sealed?)))
      (cf-assert-true!  "st-slot-ok"   (ascent-telemetry-slot-known? sn))
      (record-ascent-admission-stats! rd ud)
      (cf-assert-true!  "st-metrics"   (ascent-scheduler-metrics-valid? (ascent-scheduler-metrics)))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((sn (%slot-sym (fxmodulo (fx+ wid it) 3)))
           (idx (ascent-telemetry-slot-index sn)))
      (record-ascent-admission-stats! (fxmodulo wid 3) (fxmodulo it 2))
      (cf-assert-true! "w-sealed"  (ascent-metrics-hooks-sealed?))
      (cf-assert-true! "w-idx"     (fx>= idx 0))
      (cf-assert-true! "w-metrics" (ascent-scheduler-metrics-valid? (ascent-scheduler-metrics)))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((sc (cf-jint (cf-jref final-st "slotCode")))
           (rd (cf-jint (cf-jref final-st "reordersDelta")))
           (ud (cf-jint (cf-jref final-st "urgentDelta")))
           (sn (%slot-sym sc)))
      (cf-assert-false! "atk-slot-unk" (ascent-telemetry-slot-known? sn))
      (cf-assert-true!  "atk-slot-rej" (cf-rejects-error? (lambda () (ascent-telemetry-slot-index sn))))
      (cf-assert-true!  "atk-stat-rej" (cf-rejects-error? (lambda () (record-ascent-admission-stats! rd ud)))))))

(def (main . args)
  (conformance-funflow-main! ServerWireMetricsHooksSafetySpec. args))
