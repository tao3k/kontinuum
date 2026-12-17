;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `scenarios/concurrency-verification/control-atomic.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/scenarios/concurrency-verification/types
        :tao3k/kontinuum/scenarios/concurrency-verification/control-atomic)

(include "conformance-funflow-runner.ss")

(.def (ScenariosConcurrencyControlAtomicSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "scenarios-concurrency-control-atomic-safety"
  source-path:          "scenarios/concurrency-verification/control-atomic.ss"
  boundary-probe-id:    "scenarios-concurrency-control-atomic-safety:bounds"
  concurrency-probe-id: "scenarios-concurrency-control-atomic-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed bounds & verdict alphabet
    (cf-assert-true!  "sealed"   (control-atomic-sealed?))
    (cf-assert-true!  "v-live"   (barrier-precheck-verdict-valid? 'preserves-live))
    (cf-assert-true!  "v-burned" (barrier-precheck-verdict-valid? 'burned-before-barrier-check))
    (cf-assert-true!  "v-skip"   (barrier-precheck-verdict-valid? 'portable-skip))
    (cf-assert-false! "v-bad"    (barrier-precheck-verdict-valid? 'unknown-verdict))
    (cf-assert-false! "v-str"    (barrier-precheck-verdict-valid? "preserves-live"))

    ;; 2. Parameter bounds validator (exact edges)
    (cf-assert-true!  "p-min"    (control-atomic-params-valid? 1 1))
    (cf-assert-true!  "p-max"    (control-atomic-params-valid? 4096 1024))
    (cf-assert-false! "p-c0"     (control-atomic-params-valid? 0 1))
    (cf-assert-false! "p-cneg"   (control-atomic-params-valid? -1 1))
    (cf-assert-false! "p-chi"    (control-atomic-params-valid? 4097 1))
    (cf-assert-false! "p-b0"     (control-atomic-params-valid? 1 0))
    (cf-assert-false! "p-bneg"   (control-atomic-params-valid? 1 -1))
    (cf-assert-false! "p-bhi"    (control-atomic-params-valid? 1 1025))
    (cf-assert-false! "p-nonfx"  (control-atomic-params-valid? "4" 1))

    ;; 3. Fail-closed rejections on run-control-atomic-stress
    (cf-assert-true! "run-c0"
      (cf-rejects-error? (lambda () (run-control-atomic-stress 0 4))))
    (cf-assert-true! "run-chi"
      (cf-rejects-error? (lambda () (run-control-atomic-stress 4097 4))))
    (cf-assert-true! "run-b0"
      (cf-rejects-error? (lambda () (run-control-atomic-stress 4 0))))
    (cf-assert-true! "run-bhi"
      (cf-rejects-error? (lambda () (run-control-atomic-stress 4 1025))))

    ;; 4. Live concurrent CAS + barrier + COW algebraic effects run
    (let ((rep (run-control-atomic-stress 4 3)))
      (cf-assert-true! "rep-adm"    (control-atomic-report-admitted? rep))
      (cf-assert-eq!   "rep-win"    (control-atomic-report-oneshot-winners rep) 1)
      (cf-assert-eq!   "rep-rej"    (control-atomic-report-oneshot-rejected rep) 3)
      (cf-assert-true! "rep-promo"  (control-atomic-report-consumed-promotion-blocked? rep))
      (cf-assert-true! "rep-bar"    (control-atomic-report-barrier-blocked-capture? rep))
      (cf-assert-eq!   "rep-cow"    (control-atomic-report-multishot-cow-branches rep) 3)
      (cf-assert-eq!   "rep-tail"   (control-atomic-report-tail-effects-executed rep) 6)
      (cf-assert-eq!   "rep-live"   (control-atomic-report-live-blocks-after rep) 0)
      (cf-assert-true! "rep-zleak"  (control-atomic-report-zero-leak? rep)))

    ;; 5. Report admission rejections (corrupted winner/rejected/barrier/tail/leak)
    (cf-assert-false! "bad-not-rep" (control-atomic-report-admitted? 'bogus))
    (cf-assert-false! "bad-win-2"
      (control-atomic-report-admitted? (make-control-atomic-report 4 2 2 #t #t 3 6 0 #t)))
    (cf-assert-false! "bad-rej-2"
      (control-atomic-report-admitted? (make-control-atomic-report 4 1 2 #t #t 3 6 0 #t)))
    (cf-assert-false! "bad-promo"
      (control-atomic-report-admitted? (make-control-atomic-report 4 1 3 #f #t 3 6 0 #t)))
    (cf-assert-false! "bad-bar"
      (control-atomic-report-admitted? (make-control-atomic-report 4 1 3 #t #f 3 6 0 #t)))
    (cf-assert-false! "bad-tail"
      (control-atomic-report-admitted? (make-control-atomic-report 4 1 3 #t #t 3 5 0 #t)))
    (cf-assert-false! "bad-live"
      (control-atomic-report-admitted? (make-control-atomic-report 4 1 3 #t #t 3 6 1 #t)))
    (cf-assert-false! "bad-leak"
      (control-atomic-report-admitted? (make-control-atomic-report 4 1 3 #t #t 3 6 0 #f)))

    ;; 6. Live one-shot barrier precheck probe
    (let ((bp (probe-oneshot-barrier-precheck)))
      (cf-assert-true! "bp-struct"  (barrier-precheck-report? bp))
      (cf-assert-true! "bp-verdict" (barrier-precheck-verdict-valid? (barrier-precheck-report-verdict bp)))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((c (fx+ 1 (fxmodulo (fx+ wid iter) 32)))
          (b (fx+ 1 (fxmodulo (fx+ wid iter) 16))))
      (cf-assert-true! "p8-sealed" (control-atomic-sealed?))
      (cf-assert-true! "p8-params" (control-atomic-params-valid? c b))
      (cf-assert-true! "p8-rep"
        (control-atomic-report-admitted?
          (make-control-atomic-report c 1 (fx- c 1) #t #t b (fx* b 2) 0 #t)))))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "barrierVerdictCount"))
          (bad?  (cf-state-bool st "badBoundOrLeakAdmitted"))
          (seal? (cf-state-bool st "controlAtomicSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":verdicts") cnt 3)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (control-atomic-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ScenariosConcurrencyControlAtomicSafetySpec. args))
