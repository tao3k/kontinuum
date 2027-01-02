;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/testing/scenario-suite-runner.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/testing/scenario-suite-contract
        :tao3k/kontinuum/std/testing/scenario-suite-runner)

(include "conformance-funflow-runner.ss")

(.def (StdTestingScenarioSuiteRunnerSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-testing-scenario-suite-runner-safety"
  source-path:          "std/testing/scenario-suite-runner.ss"
  boundary-probe-id:    "std-testing-scenario-suite-runner-safety:bounds"
  concurrency-probe-id: "std-testing-scenario-suite-runner-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & closed 2-method HTTP LUT
    (cf-assert-true!  "sealed"    (scenario-suite-runner-sealed?))
    (cf-assert-true!  "engine"    (object? ScenarioTestingSuiteEngine.))
    (cf-assert-true!  "zero-ffi"  (.@ ScenarioTestingSuiteEngine. zero-ffi?))
    (cf-assert-true!  "m-get"     (scenario-http-method-admitted? "GET"))
    (cf-assert-true!  "m-post"    (scenario-http-method-admitted? "POST"))
    (cf-assert-false! "m-del"     (scenario-http-method-admitted? "DELETE"))
    (cf-assert-false! "m-put"     (scenario-http-method-admitted? "PUT"))
    (cf-assert-false! "m-sym"     (scenario-http-method-admitted? 'GET))

    ;; 2. Fail-closed host/port & HTTP status line parsers
    (let-values (((h p) (scenario-parse-http-host-port "http://127.0.0.1:8080/v1/models")))
      (cf-assert-true! "hp-h1" (string=? h "127.0.0.1"))
      (cf-assert-eq!   "hp-p1" p 8080))
    (let-values (((h p) (scenario-parse-http-host-port "https://api.example.local/")))
      (cf-assert-true! "hp-h2" (string=? h "api.example.local"))
      (cf-assert-eq!   "hp-p2" p 443))
    (let-values (((h p) (scenario-parse-http-host-port "http://127.0.0.1:99999")))
      (cf-assert-eq!   "hp-oob-hi" p 80))
    (let-values (((h p) (scenario-parse-http-host-port "https://127.0.0.1:0")))
      (cf-assert-eq!   "hp-oob-lo" p 443))
    (let-values (((h p) (scenario-parse-http-host-port #f)))
      (cf-assert-true! "hp-nonst" (and (string=? h "") (fx= p 80))))
    (cf-assert-eq! "st-200"  (scenario-parse-http-status-line "HTTP/1.1 200 OK") 200)
    (cf-assert-eq! "st-404"  (scenario-parse-http-status-line "HTTP/1.1 404 Not Found") 404)
    (cf-assert-eq! "st-oob"  (scenario-parse-http-status-line "HTTP/1.1 999 Weird") 0)
    (cf-assert-eq! "st-bad"  (scenario-parse-http-status-line #f) 0)

    ;; 3. Fail-closed method & route enforcement in scenario-http-request-json
    (let ((tgt (make-default-scenario-server-target base-url: "http://127.0.0.1:18080/" config-dir: #f api-key: #f)))
      (cf-assert-true! "tgt-ok" (scenario-server-target? tgt))
      (let ((caught-m? (with-catch (lambda (_e) #t)
                         (lambda () (scenario-http-request-json tgt "DELETE" "/health" #f) #f))))
        (cf-assert-true! "rej-method" caught-m?))
      (let ((caught-r? (with-catch (lambda (_e) #t)
                         (lambda () (scenario-http-request-json tgt "GET" "/admin/secret" #f) #f))))
        (cf-assert-true! "rej-route" caught-r?)))

    ;; 4. Pure assertion engine coverage across all core assertion kinds
    (let ((resp (hash ("status" "ok") ("score" 0.85) ("other" 0.40) ("tag" "alpha")))
          (mb   (hash ("decision_head" (hash ("weight_reloads" 0) ("reqs" 10)))))
          (ma   (hash ("decision_head" (hash ("weight_reloads" 0) ("reqs" 12))))))
      (cf-assert-true!  "a-http"    (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'http-status #f 200 #f #f #f "st") 200 resp "hello world" mb ma)))
      (cf-assert-true!  "a-jeq"     (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'json-eq '("status") "ok" #f #f #f "eq") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-jin"     (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'json-in '("tag") '("alpha" "beta") #f #f #f "in") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-jgte"    (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'json-gte '("score") #f #f 0.8 #f "gte") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-jlte"    (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'json-lte '("score") #f #f #f 0.9 "lte") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-jgt"     (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'json-gt '("score") #f #f 0.5 #f "gt") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-jlt"     (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'json-lt '("other") #f #f #f 0.5 "lt") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-jfgt"    (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'json-field-gt '("score") '("other") #f #f #f "fgt") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-jex"     (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'json-exists '("tag") #t #f #f #f "ex") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-ccont"   (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'content-contains #f "world" #f #f #f "cc") 200 resp "hello world" mb ma)))
      (cf-assert-true!  "a-cne"     (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'content-non-empty #f #t #f #f #f "cne") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-meq"     (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'metric-eq '("decision_head" "reqs") 12 #f #f #f "meq") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-mgte"    (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'metric-gte '("decision_head" "reqs") #f #f 10 #f "mgte") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-mdelta"  (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'metric-delta-gte '("decision_head" "reqs") #f #f 2 #f "md") 200 resp "hello" mb ma)))
      (cf-assert-true!  "a-zwr"     (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'zero-weight-reloads #f 0 #f #f #f "zwr") 200 resp "hello" mb ma)))
      (cf-assert-false! "a-unknown" (scenario-assertion-result-passed?
                                      (scenario-evaluate-assertion-pure (make-scenario-assertion-spec 'unknown-kind #f 0 #f #f #f "unk") 200 resp "hello" mb ma))))

    ;; 5. Report formatting, JSON serialization, fault counter reset & atomic file write
    (reset-scenario-suite-runner-fault-count!)
    (cf-assert-eq! "fault-0" (scenario-suite-runner-fault-count) 0)
    (let* ((ar  (make-scenario-assertion-result 'semantic-entails "sem" #t "swap_ok=#t" "proto=det indep=#t swap_ok=#t" "ok"))
           (cr  (make-scenario-case-report "c1" "case-one" "obj" "test-model" "hi" 'chat-completions #f
                                           200 #t 12.5 "ok" "tier1" "w1" 0.9 1 1 0 0 "exact" (list ar) #f))
           (rep (make-scenario-suite-report "suite-1" "Suite One" "http://127.0.0.1:8080" "test-model"
                                            1 1 0 #t 0 0 12.5 (list cr)))
           (txt (format-scenario-suite-report rep))
           (jh  (scenario-suite-report->json-hash rep))
           (out (string-append "/tmp/kont-ssr-test-" (number->string (##os-getpid)) ".json")))
      (cf-assert-true! "rep-txt" (and (string? txt) (> (string-length txt) 40)))
      (cf-assert-true! "rep-ja"
        (let* ((needle "judge_audit:")
               (hl (string-length txt))
               (nl (string-length needle))
               (lim (fx- hl nl)))
          (let lp ((i 0))
            (cond ((fx> i lim) #f)
                  ((string=? (substring txt i (fx+ i nl)) needle) #t)
                  (else (lp (fx+ i 1)))))))
      (cf-assert-eq!   "rep-je"  (hash-get jh "judge_evals") 1)
      (cf-assert-eq!   "rep-js"  (hash-get jh "judge_swap_consistent") 1)
      (cf-assert-eq!   "rep-ji"  (hash-get jh "judge_independent_evals") 1)
      (try
        (write-scenario-suite-report-json! out rep)
        (cf-assert-true! "rep-written" (file-exists? out))
        (finally (when (file-exists? out) (delete-file out))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true!  "p8-sealed" (scenario-suite-runner-sealed?))
    (cf-assert-true!  "p8-get"    (scenario-http-method-admitted? "GET"))
    (cf-assert-false! "p8-del"    (scenario-http-method-admitted? "DELETE"))
    (let-values (((_h p) (scenario-parse-http-host-port "http://127.0.0.1:8080")))
      (cf-assert-eq! "p8-port" p 8080)))

  check-state!:
  (lambda (st tag)
    (let ((meths (cf-state-int  st "admittedMethods"))
          (evals (cf-state-int  st "evaluatedAssertions"))
          (um?   (cf-state-bool st "unadmittedMethodObserved"))
          (po?   (cf-state-bool st "portOobObserved"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":meths") meths 2)
      (cf-assert-true!  (string-append tag ":evals") (fx>= evals 0))
      (cf-assert-false! (string-append tag ":no-um") um?)
      (cf-assert-false! (string-append tag ":no-po") po?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (scenario-suite-runner-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdTestingScenarioSuiteRunnerSafetySpec. args))
