;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXVI Unit & Loopback Live-Server Verification Suite
;;; (`t/yanxu/Std/std-declarative-scenario-testing-suite-test.ss`):
;;;   1. Sealed `:clan/poo/type` `StdTestingScopeType` + `ScenarioTestingSuiteEngineContract`
;;;      + `TemporalCausalitySuiteContract` (ZERO `Any`, ZERO C/FFI).
;;;   2. `REQ-DLTS-1`: Fail-closed closed 5-route OpenAI admissibility check.
;;;   3. `REQ-DLTS-2`: Zero-restart Dynamic Config JSON hot-sync into a watched
;;;      `Runtime.config` directory via native S-expression `interface.ss` +
;;;      exact baseline restoration on suite exit.
;;;   4. `REQ-DLTS-3`: Dual native Scheme (`.ss`) & JSON (`.json`) fixture
;;;      scaffolding, hot-editing on disk, and re-running against the SAME
;;;      live loopback OpenAI HTTP/SSE server (`server_restarts == 0`).

(import :std/test
        :std/format
        :std/encoding/json
        :std/net/http/server
        :std/time/timeout
        :std/misc/ports
        :std/os/pid
        (only-in :clan/poo/object .cc .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/interface
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/benchmarks/temporal-causality/types
        :tao3k/kontinuum/benchmarks/temporal-causality/objects)

(export std-declarative-live-testing-suite-test)

(def %jopt (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%pick-port)
  (let* ((srv (open-tcp-server (list server-address: "127.0.0.1" port-number: 0)))
         (p   (socket-info-port-number (tcp-server-socket-info srv))))
    (close-port srv)
    p))

(def (%rm-rf! path)
  (with-catch void
    (lambda ()
      (when (file-exists? path)
        (if (eq? (file-type path) 'directory)
          (begin
            (for-each (lambda (f) (%rm-rf! (path-expand f path))) (directory-files path))
            (delete-directory path))
          (delete-file path))))))

(def (%start-mock-openai-server! port cfg-dir)
  (bootstrap-serve-dynamic-config! cfg-dir)
  (set-serve-dynamic-config-poll-stride! 1)
  (let ((world-ep 1)
        (pol-ep   1)
        (last-fpm (active-serve-fact-projection-mode 'dfa-constrained))
        (last-thk (active-serve-enable-thinking? #t))
        (hits     0)
        (cblocks  0))
    (def (%sync-pol!)
      (poll-serve-dynamic-config!)
      (let ((cur-fpm (active-serve-fact-projection-mode 'dfa-constrained))
            (cur-thk (active-serve-enable-thinking? #t)))
        (when (or (not (eq? cur-fpm last-fpm)) (not (eq? cur-thk last-thk)))
          (set! last-fpm cur-fpm)
          (set! last-thk cur-thk)
          (set! pol-ep (fx+ pol-ep 1)))))
    (def (%write-json! resp obj)
      (ResponseHandler-write! resp OK '(("Content-Type" . "application/json"))
                              (string->utf8 (json->string obj))))
    (def (%dh-telemetry)
      (hash ("mounted" #t)
            ("world_epoch" world-ep)
            ("policy_epoch" pol-ep)
            ("l0_decision_hits" hits)
            ("cone_blocks" cblocks)
            ("stale_serves" 0)
            ("weight_reloads" 0)
            ("fact_projection_mode" (symbol->string last-fpm))
            ("enable_thinking_default" last-thk)))
    (def (handle-health _req resp)
      (%sync-pol!)
      (%write-json! resp (hash ("status" "ok") ("decision_head" (%dh-telemetry)))))
    (def (handle-models _req resp)
      (%write-json! resp (hash ("object" "list") ("data" (list (hash ("id" "mock-openai-model")))))))
    (def (handle-metrics _req resp)
      (%sync-pol!)
      (%write-json! resp (hash ("model" "mock-openai-model") ("decision_head" (%dh-telemetry)))))
    (def (handle-chat req resp)
      (%sync-pol!)
      (let* ((obj  (or (read-request-json req) (hash)))
             (fup  (hash-get obj "fact_updates"))
             (str? (eq? (hash-get obj "stream") #t))
             (retr? (and (list? fup) (pair? fup))))
        (when retr?
          (set! world-ep (fx+ world-ep 1))
          (set! cblocks (fx+ cblocks 1)))
        (unless retr? (set! hits (fx+ hits 1)))
        (let ((dh (hash ("tier" (if str? "l2-autoregressive-escalated"
                                    (if retr? "l1-metal-decision-head" "l0-epistemic-decision-hit")))
                        ("gpu_invoked" (or retr? str?))
                        ("sealed_to_l0" (not str?))
                        ("l2_escalated" str?)
                        ("winner_index" (if retr? 1 0))
                        ("winner_probability" (if str? 0.61 0.94))
                        ("world_epoch" world-ep)
                        ("policy_epoch" pol-ep)
                        ("fact_projection_mode" (symbol->string last-fpm)))))
          (if str?
            (let* ((c1 (json->string (hash ("object" "chat.completion.chunk")
                                           ("model" "mock-openai-model")
                                           ("choices" (list (hash ("index" 0)
                                                                  ("delta" (hash ("content" "Failover to Node C grounded in retracted Node B.")))))))))
                   (c2 (json->string (hash ("object" "chat.completion.chunk")
                                           ("model" "mock-openai-model")
                                           ("choices" (list (hash ("index" 0) ("delta" (hash)) ("finish_reason" "stop"))))
                                           ("kontinuum" (hash ("decision_head" dh))))))
                   (sse (format "data: %a\n\ndata: %a\n\ndata: [DONE]\n\n" c1 c2)))
              (ResponseHandler-write! resp OK '(("Content-Type" . "text/event-stream")) (string->utf8 sse)))
            (%write-json! resp
              (hash ("id" "mock-1") ("object" "chat.completion") ("model" "mock-openai-model")
                    ("choices" (list (hash ("index" 0)
                                           ("message" (hash ("role" "assistant")
                                                            ("content" (if retr? "Failover to Node C" "Keep Node B"))))
                                           ("finish_reason" "stop"))))
                    ("kontinuum" (hash ("decision_head" dh)))))))))
    (let ((httpd (new-http-server
                   (ServerConfig
                     mux: (new-static-mux
                            path: "/health" (new-closure-handler handle-health)
                            path: "/v1/models" (new-closure-handler handle-models)
                            path: "/metrics" (new-closure-handler handle-metrics)
                            path: "/v1/chat/completions" (new-closure-handler handle-chat)
                            path: "/v1/completions" (new-closure-handler handle-chat))
                     log: (make-quiet-http-log-sink)
                     listen: (list (format "inet4:127.0.0.1:%a" port))
                     max-connections: 32
                     request-timeout: (IOTimeout 15)
                     response-timeout: (IOTimeout 30)))))
      (Server-start! httpd)
      httpd)))

(def std-declarative-live-testing-suite-test
  (test-suite "Std.Testing Declarative Live-Server Testing Suite & Fixture Runner (Ceiling XXXVI)"

    (test-case "REQ-DLTS-5: Sealed StdTestingScopeType, LiveTestingSuiteEngine & Benchmarks.temporal-causality"
      (check (element? StdTestingScopeType (.@ Testing core exports)) => #t)
      (check (element? ScenarioTestingSuiteEngineContract ScenarioTestingSuiteEngine.) => #t)
      (check (element? TemporalCausalitySuiteContract TemporalCausalityScenarioSuite.) => #t)
      ;; Negative sealed: #t check
      (let ((rogue (.cc (.@ Testing core exports) forbidden-slot: 'nope)))
        (check (element? StdTestingScopeType rogue) => #f))
      ;; Checked-in real Temporal Causality fixture directory loads cleanly
      (let ((manifest (load-scenario-fixture-suite +temporal-causality-fixture-dir+)))
        (check (scenario-suite-manifest-suite-id manifest) => "temporal-causality-live-openai")
        (check (length (scenario-suite-manifest-cases manifest)) => 6)
        (check (map scenario-case-spec-case-id (scenario-suite-manifest-cases manifest))
               => '("Test1" "Test2" "Test3" "Test4" "Test5" "Test6"))))

    (test-case "REQ-DLTS-1: Closed 5-route OpenAI boundary rejects un-admitted routes fail-closed"
      (check (admitted-route-string? "/health") => #t)
      (check (admitted-route-string? "/v1/models") => #t)
      (check (admitted-route-string? "/metrics") => #t)
      (check (admitted-route-string? "/v1/chat/completions") => #t)
      (check (admitted-route-string? "/v1/completions") => #t)
      (check (admitted-route-string? "/admin/reset") => #f)
      (check (admitted-route-string? "/v1/embeddings") => #f)
      (check-exception (assert-admitted-scenario-route! "/admin/reset") error?))

    (test-case "REQ-DLTS-2/3/4: Zero-restart live HTTP/SSE + dynamic-config hot-sync + on-disk fixture hot-edit"
      (let* ((tmp-root (format "/tmp/kont-c36-unit-%a" (getpid)))
             (cfg-dir  (path-expand "server-cfg" tmp-root))
             (fx-dir   (path-expand "fixture-suite" tmp-root))
             (port     (%pick-port))
             (base-url (format "http://127.0.0.1:%a" port)))
        (%rm-rf! tmp-root)
        (create-directory* cfg-dir)
        (let ((httpd (%start-mock-openai-server! port cfg-dir)))
          (unwind-protect
            (let* ((orig-iface (read-file-string (path-expand "interface.ss" cfg-dir)))
                   (target     (make-default-scenario-server-target base-url: base-url config-dir: cfg-dir)))
              ;; Scaffold native `.ss` suite + `dynamic-config.json` + 3 cases (HTTP, fact_updates + hot-config, SSE)
              (scaffold-scenario-fixture-suite!
                fx-dir
                '(live-suite "loopback-tc-demo"
                   (title "Loopback Zero-Restart Demo")
                   (target-model "mock-openai-model")
                   (protocol openai)
                   (dynamic-config-file "dynamic-config.json")
                   (cases "cases/test-1.ss" "cases/test-2.ss" "cases/test-3.ss"))
                (hash ("serving" (hash ("fact-projection-mode" "dfa-constrained") ("enable-thinking" #t))))
                `(("test-1.ss" .
                   (test-case "Test1"
                     (title "Baseline L0")
                     (objective "Verify initial OpenAI HTTP response")
                     (endpoint "/v1/chat/completions")
                     (prompt "Check Node B baseline")
                     (assertions
                       (obj (kind http-status) (expected 200))
                       (obj (kind content-contains) (expected "Keep Node B")))))
                  ("test-2.ss" .
                   (test-case "Test2"
                     (title "Hot Config Swap + Fact Retract")
                     (objective "Hot-swap dynamic config and retract fact without restarting server")
                     (endpoint "/v1/chat/completions")
                     (prompt "Retract Node B under decision-head mode")
                     (dynamic-config (obj ("serving" (obj ("fact-projection-mode" "decision-head") ("enable-thinking" #f)))))
                     (fact-updates (obj (id "fact:node-b") (retract #t) (valid #f) (valid-time 1002) (knowledge-time 1002)))
                     (assertions
                       (obj (kind http-status) (expected 200))
                       (obj (kind json-eq) (path (list "kontinuum" "decision_head" "fact_projection_mode")) (expected "decision-head"))
                       (obj (kind metric-delta-gte) (path (list "decision_head" "world_epoch")) (min 1))
                       (obj (kind metric-delta-gte) (path (list "decision_head" "policy_epoch")) (min 1))
                       (obj (kind zero-weight-reloads)))))
                  ("test-3.ss" .
                   (test-case "Test3"
                     (title "SSE Streaming Escalation")
                     (objective "Verify streaming SSE explanation over live server")
                     (endpoint "/v1/chat/completions")
                     (stream #t)
                     (prompt "Explain Node C failover")
                     (assertions
                       (obj (kind http-status) (expected 200))
                       (obj (kind json-eq) (path (list "sse_done")) (expected #t))
                       (obj (kind content-contains) (expected "Failover to Node C")))))))
              ;; Pass 1 against running server
              (let ((rep1 (run-scenario-fixture-suite! target (load-scenario-fixture-suite fx-dir))))
                (display (format-scenario-suite-report rep1))
                (check (scenario-suite-report-passed? rep1) => #t)
                (check (scenario-suite-report-total-cases rep1) => 3)
                (check (scenario-suite-report-server-restarts rep1) => 0)
                (check (scenario-suite-report-weight-reloads-delta rep1) => 0)
                (check (element? ScenarioSuiteReportContract (scenario-suite-report->poo rep1)) => #t))
              ;; Verify baseline `interface.ss` was cleanly restored on suite exit (no config leak!)
              (let ((after-iface (call-with-input-file (path-expand "interface.ss" cfg-dir) read))
                    (orig-form   (call-with-input-string orig-iface read)))
                (check after-iface => orig-form))
              ;; Hot-edit a JSON case (`cases/test-4.json`) on disk and re-run against the SAME server!
              (call-with-output-file
                (path-expand "cases/test-4.json" fx-dir)
                (lambda (p)
                  (display (json->string
                             (hash ("id" "Test4")
                                   ("title" "Hot-Added JSON Case (Zero Server Restart)")
                                   ("objective" "Verify editing fixture directory adds Test4 without restarting server")
                                   ("endpoint" "/v1/models")
                                   ("assertions" (list (hash ("kind" "http-status") ("expected" 200))
                                                       (hash ("kind" "json-eq") ("path" '("object")) ("expected" "list"))))))
                           p)))
              (call-with-output-file
                (path-expand "suite.ss" fx-dir)
                (lambda (p)
                  (pretty-print
                    '(live-suite "loopback-tc-demo"
                       (title "Loopback Zero-Restart Demo (Hot-Edited)")
                       (target-model "mock-openai-model")
                       (protocol openai)
                       (dynamic-config-file "dynamic-config.json"))
                    p)))
              ;; Pass 2 against the EXACT SAME running server (zero restart!)
              (let ((rep2 (run-scenario-fixture-suite! target (load-scenario-fixture-suite fx-dir))))
                (check (scenario-suite-report-passed? rep2) => #t)
                (check (scenario-suite-report-total-cases rep2) => 4)
                (check (scenario-suite-report-server-restarts rep2) => 0)
                (check (scenario-suite-report-weight-reloads-delta rep2) => 0)))
            (begin
              (with-catch void (lambda () (Server-stop! httpd)))
              (%rm-rf! tmp-root))))))))
