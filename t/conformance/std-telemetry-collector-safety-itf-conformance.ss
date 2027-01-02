;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/telemetry/collector.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/telemetry/types
        :tao3k/kontinuum/std/telemetry/collector)

(include "conformance-funflow-runner.ss")

(.def (StdTelemetryCollectorSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-telemetry-collector-safety"
  source-path:          "std/telemetry/collector.ss"
  boundary-probe-id:    "std-telemetry-collector-safety:bounds"
  concurrency-probe-id: "std-telemetry-collector-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. 60-bit saturating addition & slot/param validators
    (cf-assert-eq! "sat-normal"  (telemetry-u60-saturating-add 10 25) 35)
    (cf-assert-eq! "sat-neg-a"   (telemetry-u60-saturating-add -5 7) 7)
    (cf-assert-eq! "sat-neg-b"   (telemetry-u60-saturating-add 7 -5) 7)
    (cf-assert-eq! "sat-ceil"    (telemetry-u60-saturating-add +metric-slot-u60-max+ 1) +metric-slot-u60-max+)
    (cf-assert-eq! "sat-near"    (telemetry-u60-saturating-add (fx- +metric-slot-u60-max+ 5) 10) +metric-slot-u60-max+)
    (cf-assert-eq! "sat-exact"   (telemetry-u60-saturating-add (fx- +metric-slot-u60-max+ 5) 5) +metric-slot-u60-max+)

    (cf-assert-true!  "idx-ok-0"    (telemetry-slot-index-valid? 0 4))
    (cf-assert-true!  "idx-ok-3"    (telemetry-slot-index-valid? 3 4))
    (cf-assert-false! "idx-bad-neg" (telemetry-slot-index-valid? -1 4))
    (cf-assert-false! "idx-bad-eq"  (telemetry-slot-index-valid? 4 4))
    (cf-assert-false! "idx-bad-typ" (telemetry-slot-index-valid? #f 4))

    (cf-assert-true!  "prm-ok"      (telemetry-sink-params-valid? 4 '(req_ok req-err)))
    (cf-assert-false! "prm-bad-0"   (telemetry-sink-params-valid? 0 '()))
    (cf-assert-false! "prm-bad-neg" (telemetry-sink-params-valid? -2 '()))
    (cf-assert-false! "prm-bad-tag" (telemetry-sink-params-valid? 4 '("bad")))
    (cf-assert-true!  "init-err-0"  (cf-rejects-error? (lambda () (make-still-telemetry-sink 0 '()))))
    (cf-assert-true!  "init-err-tg" (cf-rejects-error? (lambda () (make-still-telemetry-sink 4 '("bad")))))

    ;; 2. Live still-slab sink registration, saturating recording, OOB read, reset
    (let ((sink (make-still-telemetry-sink 2 '(clean_metric))))
      (cf-assert-eq! "idx-clean"   (telemetry-sink-slot-index sink 'clean_metric) 0)
      (cf-assert-eq! "idx-missing" (telemetry-sink-slot-index sink 'absent) -1)
      (cf-assert-eq! "reg-idemp"   (telemetry-sink-register-slot! sink 'clean_metric) 0)
      (cf-assert-eq! "reg-second"  (telemetry-sink-register-slot! sink 'req-lat/p99.us) 1)
      (cf-assert-true! "reg-full-err"
        (cf-rejects-error? (lambda () (telemetry-sink-register-slot! sink 'third_overflow))))

      ;; Record samples: normal, negative clamped to 0, OOB slot ignored, near-u60 saturation
      (telemetry-sink-record-sample! sink 'clean_metric 100)
      (telemetry-sink-record-sample! sink 'clean_metric -50)
      (telemetry-sink-record-slot!   sink 99 500)
      (let-values (((c s mx lv) (telemetry-sink-read-slot sink 0)))
        (cf-assert-eq! "s0-cnt"  c 2)
        (cf-assert-eq! "s0-sum"  s 100)
        (cf-assert-eq! "s0-max"  mx 100)
        (cf-assert-eq! "s0-last" lv 0))
      (let-values (((co _so _mo _lo) (telemetry-sink-read-slot sink -1)))
        (cf-assert-eq! "oob-read-neg" co -1))
      (let-values (((co _so _mo _lo) (telemetry-sink-read-slot sink 2)))
        (cf-assert-eq! "oob-read-hi" co -1))

      ;; Saturation check on slot 1
      (telemetry-sink-record-slot! sink 1 +metric-slot-u60-max+)
      (telemetry-sink-record-slot! sink 1 500)
      (let-values (((c1 s1 mx1 _l1) (telemetry-sink-read-slot sink 1)))
        (cf-assert-eq! "s1-cnt" c1 2)
        (cf-assert-eq! "s1-sum" s1 +metric-slot-u60-max+)
        (cf-assert-eq! "s1-max" mx1 +metric-slot-u60-max+))

      ;; Snapshot, alist, and zero-alloc/sanitized Prometheus export
      (let ((al    (telemetry-sink-snapshot->alist sink))
            (lines (telemetry-sink-prometheus-lines sink)))
        (cf-assert-eq! "snap-len"  (length al) 2)
        (cf-assert-eq! "prom-len"  (length lines) 6)
        (cf-assert-eq! "prom-l0"   (car lines) "kontinuum_clean_metric_count 2")
        (cf-assert-eq! "prom-l3"   (list-ref lines 3) "kontinuum_req_lat_p99_us_count 2"))

      ;; CLOS-MOP collector mixin + SRFI-226 capability-passing effect
      (let ((col (.cc ServingPlaneTelemetryMixin. telemetry-sink: sink)))
        (cf-assert-eq! "clos-collect-len" (length (telemetry-collect col)) 2)
        (cf-assert-eq! "clos-prom-len"    (length (telemetry-prometheus-lines col)) 6))
      (with-telemetry-sink (emit sink)
        (record-telemetry-metric! emit 'clean_metric 25)
        (record-telemetry-slot!   emit 0 5))
      (let-values (((c s _m _l) (telemetry-sink-read-slot sink 0)))
        (cf-assert-eq! "cap-cnt" c 4)
        (cf-assert-eq! "cap-sum" s 130))

      ;; In-place reset zeroes counters while keeping slots
      (telemetry-sink-reset! sink)
      (let-values (((c s mx lv) (telemetry-sink-read-slot sink 0)))
        (cf-assert-eq! "rst-cnt"  c 0)
        (cf-assert-eq! "rst-sum"  s 0)
        (cf-assert-eq! "rst-max"  mx 0)
        (cf-assert-eq! "rst-last" lv 0))))

  state-check!:
  (lambda (st _idx)
    (let* ((cap  (cf-jint  (cf-jref st "capacity")))
           (used (cf-jint  (cf-jref st "usedSlots")))
           (cnt  (cf-jint  (cf-jref st "slotCount")))
           (sm   (cf-jint  (cf-jref st "slotSum")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (sink (make-still-telemetry-sink cap '(m0))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-used-le"   (fx<= used cap))
      (cf-assert-true!  "st-cnt-ge0"   (fx>= cnt 0))
      (telemetry-sink-record-slot! sink 0 sm)
      (let-values (((c s _m _l) (telemetry-sink-read-slot sink 0)))
        (cf-assert-eq! "st-rec-c" c 1)
        (cf-assert-eq! "st-rec-s" s sm))))

  concurrency-step!:
  (lambda (wid it)
    (let ((sink (make-still-telemetry-sink 2 '(fast_slot dirty-slot.us))))
      (telemetry-sink-record-slot! sink 0 (fx+ wid it))
      (telemetry-sink-record-slot! sink 1 +metric-slot-u60-max+)
      (telemetry-sink-record-slot! sink 1 7)
      (let-values (((_c1 s1 _m1 _l1) (telemetry-sink-read-slot sink 1)))
        (cf-assert-eq! "w-sat-sum" s1 +metric-slot-u60-max+))
      (cf-assert-eq! "w-prom-len" (length (telemetry-sink-prometheus-lines sink)) 6)))

  attack-check!:
  (lambda (final-st _doc)
    (let ((cap (cf-jint (cf-jref final-st "capacity")))
          (sm  (cf-jint (cf-jref final-st "slotSum"))))
      (cf-assert-false! "attack-cap0-rejected" (telemetry-sink-params-valid? cap '()))
      (cf-assert-true!  "attack-cap0-init-err"
        (cf-rejects-error? (lambda () (make-still-telemetry-sink cap '()))))
      (cf-assert-eq!    "attack-u60-wrap-clamped"
        (telemetry-u60-saturating-add +metric-slot-u60-max+ 99) +metric-slot-u60-max+)
      (cf-assert-eq!    "attack-neg-clamped"
        (telemetry-u60-saturating-add sm 0) 0))))

(def (main . args)
  (conformance-funflow-main! StdTelemetryCollectorSafetySpec. args))
