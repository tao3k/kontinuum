;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/testing/scenario-suite-contract.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/testing/scenario-suite-contract)

(include "conformance-funflow-runner.ss")

(def %p8-admitted-routes
  '("/health" "/v1/models" "/metrics" "/v1/chat/completions" "/v1/completions"))

(def %p8-sample-target
  (make-scenario-server-target "http://127.0.0.1:8080" #f #f 30 #t))

(def %p8-sample-suite-ok
  (make-scenario-suite-report "suite-a" "Title" "http://127.0.0.1:8080" "qwen"
                              3 3 0 #t 0 0 12.5 '()))

(.def (StdTestingScenarioSuiteContractSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-testing-scenario-suite-contract-safety"
  source-path:          "std/testing/scenario-suite-contract.ss"
  boundary-probe-id:    "std-testing-scenario-suite-contract-safety:bounds"
  concurrency-probe-id: "std-testing-scenario-suite-contract-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO facade & closed 5-route LUT round-trip + fail-closed rejection
    (cf-assert-true!  "sealed"    (scenario-suite-contract-sealed?))
    (cf-assert-true!  "facade"    (object? ScenarioSuiteContractFacade.))
    (cf-assert-eq!    "rcount"    (.@ ScenarioSuiteContractFacade. admitted-route-count) 5)
    (for-each
      (lambda (r)
        (cf-assert-true! "adm-str" (admitted-route-string? r))
        (let ((sym (route-string->symbol r)))
          (cf-assert-true! "sym-elem" (element? AdmittedRouteSymbol sym))
          (cf-assert-true! "rt-str"   (string=? (route-symbol->string sym) r))
          (cf-assert-eq!   "assert-r" (assert-admitted-scenario-route! r) sym)))
      %p8-admitted-routes)
    (for-each
      (lambda (bad)
        (cf-assert-false! "rej-str"  (admitted-route-string? bad))
        (cf-assert-false! "rej-sym"  (route-string->symbol bad))
        (cf-assert-true!  "rej-err"  (cf-rejects-error? (lambda () (assert-admitted-scenario-route! bad)))))
      '("/admin/reset" "/debug/eval" "" "/v1/unknown" 42 #f))
    (cf-assert-true! "bad-sym-err" (cf-rejects-error? (lambda () (route-symbol->string 'admin))))
    (cf-assert-true! "bad-num-err" (cf-rejects-error? (lambda () (route-symbol->string 99))))

    ;; 2. POO target, case-report & suite-report projections + verdict conservation
    (let ((tp (scenario-server-target->poo %p8-sample-target)))
      (cf-assert-true! "tp-elem" (element? ScenarioServerTargetContract tp)))
    (cf-assert-true! "tp-bad-timeout"
      (cf-rejects-error?
        (lambda ()
          (scenario-server-target->poo
            (make-scenario-server-target "http://127.0.0.1:8080" #f #f 0 #t)))))
    (let* ((cr (make-scenario-case-report
                 "c1" "t1" "obj1" "qwen" "hi" 'chat-completions #f
                 200 #t 4.2 "ok" "L0" "win" 0.99 1 1 0 0 "exact" '() #f))
           (cp (scenario-case-report->poo cr)))
      (cf-assert-true! "cp-elem" (element? ScenarioCaseReportContract cp)))
    (cf-assert-true! "cr-bad-route"
      (cf-rejects-error?
        (lambda ()
          (scenario-case-report->poo
            (make-scenario-case-report
              "c2" "t2" "obj2" "qwen" "hi" 'rogue-route #f
              200 #t 4.2 "ok" "L0" "win" 0.99 1 1 0 0 "exact" '() #f)))))

    ;; Valid passing and failing suite reports
    (cf-assert-true! "sr-ok-cons" (scenario-suite-report-consistent? %p8-sample-suite-ok))
    (cf-assert-true! "sr-ok-poo"  (element? ScenarioSuiteReportContract (scenario-suite-report->poo %p8-sample-suite-ok)))
    (let ((sr-fail (make-scenario-suite-report "suite-b" "Fail" "http://127.0.0.1:8080" "qwen"
                                               3 2 1 #f 0 0 9.0 '())))
      (cf-assert-true! "sr-fail-cons" (scenario-suite-report-consistent? sr-fail))
      (cf-assert-true! "sr-fail-poo"  (element? ScenarioSuiteReportContract (scenario-suite-report->poo sr-fail))))

    ;; Inconsistent accounting or restart-with-pass MUST fail closed!
    (let ((bad-sum (make-scenario-suite-report "s1" "Bad" "http://127.0.0.1:8080" "qwen" 5 2 1 #f 0 0 1.0 '()))
          (bad-pass (make-scenario-suite-report "s2" "Bad" "http://127.0.0.1:8080" "qwen" 3 2 1 #t 0 0 1.0 '()))
          (bad-rst  (make-scenario-suite-report "s3" "Bad" "http://127.0.0.1:8080" "qwen" 2 2 0 #t 1 0 1.0 '()))
          (bad-neg  (make-scenario-suite-report "s4" "Bad" "http://127.0.0.1:8080" "qwen" -1 0 -1 #f 0 0 1.0 '())))
      (cf-assert-false! "bad-sum"   (scenario-suite-report-consistent? bad-sum))
      (cf-assert-false! "bad-pass"  (scenario-suite-report-consistent? bad-pass))
      (cf-assert-false! "bad-rst"   (scenario-suite-report-consistent? bad-rst))
      (cf-assert-false! "bad-neg"   (scenario-suite-report-consistent? bad-neg))
      (cf-assert-false! "bad-type"  (scenario-suite-report-consistent? 'nope))
      (cf-assert-true!  "bad-sum-e" (cf-rejects-error? (lambda () (scenario-suite-report->poo bad-sum))))
      (cf-assert-true!  "bad-pas-e" (cf-rejects-error? (lambda () (scenario-suite-report->poo bad-pass))))
      (cf-assert-true!  "bad-rst-e" (cf-rejects-error? (lambda () (scenario-suite-report->poo bad-rst))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (scenario-suite-contract-sealed?))
    (let* ((idx (fxmodulo (fx+ wid iter) 5))
           (r   (list-ref %p8-admitted-routes idx))
           (sym (route-string->symbol r)))
      (cf-assert-true! "p8-rt" (string=? (route-symbol->string sym) r)))
    (cf-assert-false! "p8-bad" (admitted-route-string? "/admin/override"))
    (cf-assert-true!  "p8-ok"  (scenario-suite-report-consistent? %p8-sample-suite-ok)))

  check-state!:
  (lambda (st tag)
    (let ((rc    (cf-state-int  st "admittedRouteCount"))
          (bad?  (cf-state-bool st "unadmittedRouteOrVerdictDriftObserved"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":routes") rc 5)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (scenario-suite-contract-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdTestingScenarioSuiteContractSafetySpec. args))
