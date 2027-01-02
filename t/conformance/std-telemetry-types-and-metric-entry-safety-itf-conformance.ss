;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/telemetry/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/telemetry/types)

(include "conformance-funflow-runner.ss")

(.def (StdTelemetryTypesAndMetricEntrySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-telemetry-types-and-metric-entry-safety"
  source-path:          "std/telemetry/types.ss"
  boundary-probe-id:    "std-telemetry-types-and-metric-entry-safety:bounds"
  concurrency-probe-id: "std-telemetry-types-and-metric-entry-safety:p8-storm"
  attack-probe-id:      "std-telemetry-types-and-metric-entry-safety:attack:phantom-or-max-drift"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((c  (cf-jint (cf-jref st "sampleCount")))
           (s  (cf-jint (cf-jref st "sumVal")))
           (mx (cf-jint (cf-jref st "maxVal")))
           (lv (cf-jint (cf-jref st "lastVal")))
           (e  (make-checked-metric-entry 'decode.latency c s mx lv))
           (al (list 'decode.latency (cons 'count c) (cons 'sum s) (cons 'max mx) (cons 'last lv))))
      (cf-assert-true! "replay-entry-type" (element? MetricEntryType e))
      (cf-assert-true! "replay-alist-type" (element? MetricAlistEntryType al))
      (cf-assert-eq! "replay-mean" (metric-entry-mean-quotient e) (if (fx= c 0) 0 (fxquotient s c)))))

  boundary-check!:
  (lambda ()
    (let ((empty-sym (string->symbol "")))
      ;; 1. Checked metric-entry constructor & algebraic coherence
      (let ((e0 (make-checked-metric-entry 'lat.zero 0 0 0 0))
            (e1 (make-checked-metric-entry 'lat.eq 1 50 50 50))
            (e2 (make-checked-metric-entry 'lat.multi 4 240 90 40)))
        (cf-assert-true! "e0-coh" (element? MetricEntryType e0))
        (cf-assert-eq! "e0-mean" (metric-entry-mean-quotient e0) 0)
        (cf-assert-true! "e1-coh" (element? MetricEntryType e1))
        (cf-assert-eq! "e1-mean" (metric-entry-mean-quotient e1) 50)
        (cf-assert-true! "e2-coh" (element? MetricEntryType e2))
        (cf-assert-eq! "e2-mean" (metric-entry-mean-quotient e2) 60))

      ;; 2. Reject forged or incoherent metric-entry structs
      (cf-assert-false! "ent-nonstruct" (metric-entry-coherent? 'not-entry))
      (cf-assert-false! "ent-empty-name" (metric-entry-coherent? (make-metric-entry empty-sym 0 0 0 0)))
      (cf-assert-false! "ent-neg-count" (metric-entry-coherent? (make-metric-entry 'm -1 0 0 0)))
      (cf-assert-false! "ent-zero-sum" (metric-entry-coherent? (make-metric-entry 'm 0 1 0 0)))
      (cf-assert-false! "ent-zero-max" (metric-entry-coherent? (make-metric-entry 'm 0 0 1 0)))
      (cf-assert-false! "ent-zero-last" (metric-entry-coherent? (make-metric-entry 'm 0 0 0 1)))
      (cf-assert-false! "ent-max-lt-last" (metric-entry-coherent? (make-metric-entry 'm 2 100 30 50)))
      (cf-assert-true! "mk-rej-neg-cnt" (cf-rejects-error? (lambda () (make-checked-metric-entry 'm -1 0 0 0))))
      (cf-assert-true! "mk-rej-phantom" (cf-rejects-error? (lambda () (make-checked-metric-entry 'm 0 5 0 0))))
      (cf-assert-true! "mk-rej-max-lt" (cf-rejects-error? (lambda () (make-checked-metric-entry 'm 2 50 10 20))))
      (cf-assert-true! "mk-rej-empty-nm" (cf-rejects-error? (lambda () (make-checked-metric-entry empty-sym 0 0 0 0))))

      ;; 3. Single-pass bitmask MetricAlistEntryType validator
      (cf-assert-true! "al-reordered-valid"
        (element? MetricAlistEntryType
          '(decode.us (last . 40) (max . 80) (sum . 120) (count . 2))))
      (cf-assert-true! "al-zero-valid"
        (metric-alist-entry-valid? '(decode.us (count . 0) (sum . 0) (max . 0) (last . 0))))
      (cf-assert-false! "al-nonpair" (metric-alist-entry-valid? 42))
      (cf-assert-false! "al-bad-name" (metric-alist-entry-valid? '("str" (count . 0) (sum . 0) (max . 0) (last . 0))))
      (cf-assert-false! "al-empty-name" (metric-alist-entry-valid? `(,empty-sym (count . 0) (sum . 0) (max . 0) (last . 0))))
      (cf-assert-false! "al-improper-tail" (metric-alist-entry-valid? '(m (count . 0) . 1)))
      (cf-assert-false! "al-nonpair-kv" (metric-alist-entry-valid? '(m 42)))
      (cf-assert-false! "al-nonfx-val" (metric-alist-entry-valid? '(m (count . "0") (sum . 0) (max . 0) (last . 0))))
      (cf-assert-false! "al-unk-key" (metric-alist-entry-valid? '(m (count . 0) (sum . 0) (max . 0) (last . 0) (extra . 1))))
      (cf-assert-false! "al-dup-key" (metric-alist-entry-valid? '(m (count . 0) (count . 0) (sum . 0) (max . 0) (last . 0))))
      (cf-assert-false! "al-missing-key" (metric-alist-entry-valid? '(m (count . 1) (sum . 10) (max . 10))))
      (cf-assert-false! "al-phantom" (metric-alist-entry-valid? '(m (count . 0) (sum . 5) (max . 0) (last . 0))))
      (cf-assert-false! "al-max-lt-last" (metric-alist-entry-valid? '(m (count . 2) (sum . 40) (max . 10) (last . 20))))
      (cf-assert-false! "sink-type-bad" (element? TelemetrySinkType 'not-sink))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((c  (fx+ 1 (fxmodulo (fx+ tid iter) 4)))
           (lv (fx+ 10 iter))
           (mx (fx+ lv tid))
           (s  (fx* c lv))
           (e  (make-checked-metric-entry 'worker.lat c s mx lv))
           (al (list 'worker.lat (cons 'count c) (cons 'sum s) (cons 'max mx) (cons 'last lv))))
      (cf-assert-true! "w-ent" (metric-entry-coherent? e))
      (cf-assert-eq! "w-mean" (metric-entry-mean-quotient e) lv)
      (cf-assert-true! "w-al" (metric-alist-entry-valid? al))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((c  (cf-jint (cf-jref final-st "sampleCount")))
           (s  (cf-jint (cf-jref final-st "sumVal")))
           (mx (cf-jint (cf-jref final-st "maxVal")))
           (lv (cf-jint (cf-jref final-st "lastVal")))
           (bad-e  (make-metric-entry 'forged c s mx lv))
           (bad-al (list 'forged (cons 'count c) (cons 'sum s) (cons 'max mx) (cons 'last lv))))
      (cf-assert-false! "attack-bad-entry" (metric-entry-coherent? bad-e))
      (cf-assert-false! "attack-bad-alist" (metric-alist-entry-valid? bad-al))
      (cf-assert-true! "attack-mk-rej" (cf-rejects-error? (lambda () (make-checked-metric-entry 'forged c s mx lv)))))))

(def (main . args)
  (conformance-funflow-main! StdTelemetryTypesAndMetricEntrySpec. args))
