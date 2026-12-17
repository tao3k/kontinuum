;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/pipelines/stages.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/types
        :tao3k/kontinuum/std/pipelines/stages)

(include "conformance-funflow-runner.ss")

(define-pipeline-stage %TestIncStage. (GuardStageMixin.)
  (feature: 'test-inc-stage)
  (implementation: 'test-inc-stage-impl)
  (stage-name: 'inc-stage)
  (guard: (ctx) (and (fixnum? ctx) (fx>= ctx 0)))
  (step: (ctx _escape!) (fx+ ctx 1)))

(define-pipeline-stage %TestEscapeStage. (ShortCircuitStageMixin.)
  (feature: 'test-escape-stage)
  (implementation: 'test-escape-stage-impl)
  (stage-name: 'escape-stage)
  (step: (ctx escape!)
    (if (and (fixnum? ctx) (fx>= ctx 10))
      (escape! (fx* ctx 100))
      (fx+ ctx 2))))

(.def (StdPipelinesStagesSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-pipelines-stages-safety"
  source-path:          "std/pipelines/stages.ss"
  boundary-probe-id:    "std-pipelines-stages-safety:bounds"
  concurrency-probe-id: "std-pipelines-stages-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed prototypes & O(1) status/clause LUTs
    (cf-assert-true!  "stages-sealed"  (std-pipelines-stages-sealed?))
    (cf-assert-true!  "st-completed"   (pipeline-outcome-status-known? 'completed))
    (cf-assert-true!  "st-shortcirc"   (pipeline-outcome-status-known? 'short-circuited))
    (cf-assert-true!  "st-rejected"    (pipeline-outcome-status-known? 'rejected))
    (cf-assert-false! "st-bogus"       (pipeline-outcome-status-known? 'unknown))
    (cf-assert-false! "st-str"         (pipeline-outcome-status-known? "completed"))
    (cf-assert-true!  "cl-feat"        (pipeline-stage-clause-known? feature:))
    (cf-assert-true!  "cl-step"        (pipeline-stage-clause-known? step:))
    (cf-assert-true!  "cl-slots"       (pipeline-stage-clause-known? slots:))
    (cf-assert-false! "cl-bogus"       (pipeline-stage-clause-known? bogus:))
    (cf-assert-false! "cl-sym"         (pipeline-stage-clause-known? 'step))

    ;; 2. Stage element validation + typed `PipelineStageIface` execution
    (let* ((st-add (make-typed-pipeline-stage 'add-3 (lambda (x) (and (fixnum? x) (fx>= x 0))) (lambda (x) (fx+ x 3))))
           (st-dbl (make-typed-pipeline-stage 'dbl   (lambda (x) (fixnum? x))                 (lambda (x) (fx* x 2))))
           (sink   (make-still-telemetry-sink 8 '(add-3 dbl inc-stage escape-stage pipeline-short-circuits))))
      (cf-assert-true!  "elem-iface"   (pipeline-stage-element? st-add))
      (cf-assert-true!  "elem-poo"     (pipeline-stage-element? PipelineStageBase.))
      (cf-assert-false! "elem-bad"     (pipeline-stage-element? 42))

      ;; Completed typed pipeline with telemetry sink
      (let ((out (run-pipeline-stages (list st-add st-dbl) 4 telemetry-sink: sink)))
        (cf-assert-eq!    "ok-status"  (pipeline-outcome-status out) 'completed)
        (cf-assert-eq!    "ok-term"    (pipeline-outcome-terminal-stage out) 'dbl)
        (cf-assert-eq!    "ok-val"     (pipeline-outcome-value out) 14)
        (cf-assert-false! "ok-sc"      (pipeline-outcome-short-circuited? out))
        (cf-assert-eq!    "ok-vis"     (pipeline-outcome-visited-stages out) '(add-3 dbl)))

      ;; Rejected typed pipeline when guard fails
      (let ((out-rej (run-pipeline-stages (list st-add st-dbl) -5)))
        (cf-assert-eq!   "rej-status"  (pipeline-outcome-status out-rej) 'rejected)
        (cf-assert-eq!   "rej-term"    (pipeline-outcome-terminal-stage out-rej) 'add-3)
        (cf-assert-true! "rej-sc"      (pipeline-outcome-short-circuited? out-rej))
        (cf-assert-eq!   "rej-vis"     (pipeline-outcome-visited-stages out-rej) '(add-3)))

      ;; Empty pipeline
      (let ((out-em (run-pipeline-stages '() 99)))
        (cf-assert-eq!   "em-status"   (pipeline-outcome-status out-em) 'completed)
        (cf-assert-eq!   "em-term"     (pipeline-outcome-terminal-stage out-em) 'empty)
        (cf-assert-eq!   "em-val"      (pipeline-outcome-value out-em) 99))

      ;; POO stages + SRFI-226 short-circuit escape + guard rejection + ColdNovelty bypass
      (let ((out-poo (run-pipeline-stages (list %TestIncStage. %TestEscapeStage. st-dbl) 10 telemetry-sink: sink))
            (out-pgo (run-pipeline-stages (list %TestIncStage. %TestEscapeStage.) 2))
            (out-prj (run-pipeline-stages (list %TestIncStage. %TestEscapeStage.) -1))
            (cold    (stage-dispatch %TestEscapeStage. ColdNoveltyServingRegime. 7)))
        (cf-assert-eq!   "sc-status"   (pipeline-outcome-status out-poo) 'short-circuited)
        (cf-assert-eq!   "sc-term"     (pipeline-outcome-terminal-stage out-poo) 'escape-stage)
        (cf-assert-eq!   "sc-val"      (pipeline-outcome-value out-poo) 1100)
        (cf-assert-true! "sc-flag"     (pipeline-outcome-short-circuited? out-poo))
        (cf-assert-eq!   "sc-vis"      (pipeline-outcome-visited-stages out-poo) '(inc-stage escape-stage))
        (cf-assert-eq!   "pgo-val"     (pipeline-outcome-value out-pgo) 5)
        (cf-assert-eq!   "prj-status"  (pipeline-outcome-status out-prj) 'rejected)
        (cf-assert-eq!   "cold-status" (lifecycle-result-reason cold) 'cold-novelty-bypass))

      ;; Fail-closed validation errors on bogus stage / sink / regime
      (cf-assert-true! "bad-stage-err"  (cf-rejects-error? (lambda () (run-pipeline-stages '(42) 1))))
      (cf-assert-true! "bad-sink-err"   (cf-rejects-error? (lambda () (run-pipeline-stages (list st-add) 1 telemetry-sink: "bogus-sink"))))
      (cf-assert-true! "bad-regime-err" (cf-rejects-error? (lambda () (run-pipeline-stages (list st-add) 1 regime: 'bogus-regime))))))

  state-check!:
  (lambda (st _idx)
    (let* ((sc  (cf-jint  (cf-jref st "statusCount")))
           (cc  (cf-jint  (cf-jref st "clauseCount")))
           (bad (cf-jbool (cf-jref st "badElementAdmitted")))
           (se  (cf-jbool (cf-jref st "stagesSealed")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-false! "st-no-bad"    bad)
      (cf-assert-true!  "st-sealed"    (and se (std-pipelines-stages-sealed?)))
      (cf-assert-eq!    "st-sc"        sc 3)
      (cf-assert-eq!    "st-cc"        cc 6)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((seed (fx+ 10 (fxmodulo (fx+ wid it) 5)))
           (out  (run-pipeline-stages (list %TestIncStage. %TestEscapeStage.) seed)))
      (cf-assert-true! "w-sealed" (std-pipelines-stages-sealed?))
      (cf-assert-eq!   "w-status" (pipeline-outcome-status out) 'short-circuited)
      (cf-assert-eq!   "w-val"    (pipeline-outcome-value out) (fx* (fx+ seed 1) 100))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((bad (cf-jbool (cf-jref final-st "badElementAdmitted"))))
      (cf-assert-true!  "atk-bad-flag" bad)
      (cf-assert-false! "atk-elem-bad" (pipeline-stage-element? "evil-stage"))
      (cf-assert-true!  "atk-stage-rej" (cf-rejects-error? (lambda () (run-pipeline-stages '("evil-stage") 0))))
      (cf-assert-true!  "atk-sink-rej"  (cf-rejects-error? (lambda () (run-pipeline-stages '() 0 telemetry-sink: 123)))))))

(def (main . args)
  (conformance-funflow-main! StdPipelinesStagesSafetySpec. args))
