;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXVI Real-LLM Live-Server Temporal Causality Testing Suite E2E
;;; (`t/integration/server/temporal-causality-suite-e2e-test.ss`):
;;;
;;; Starts ONE persistent real Apple Silicon Metal `OpenJEV-4B Q4_0` OpenAI
;;; HTTP/SSE server (or attaches to `KONTINUUM_LIVE_SERVER_URL` if already
;;; running!) and executes the checked-in declarative fixture suite
;;; `benchmarks/temporal-causality/fixtures/openai-temporal-causality`:
;;;   - Test1: Baseline causal grounding (`L1` -> `L0` seal)
;;;   - Test2: Unchanged world-epoch lock-free `L0` collapse hit (`0` GPU)
;;;   - Test3: Live bi-temporal `fact_updates` retraction (`world_epoch`++, `cone_blocks`++, `stale_serves=0`)
;;;   - Test4: Disjoint causal cone grounding & immunity
;;;   - Test5: Zero-restart Dynamic Config JSON hot-reload (`fact-projection-mode=decision-head`, `enable-thinking=#f`, `policy_epoch`++, `weight_reloads=0`)
;;;   - Test6: Real-LLM SSE streaming `L1 -> L2` causal explanation escalation
;;; Then hot-edits a temporary fixture copy on disk and runs a second pass
;;; against the EXACT SAME running server (`server_restarts == 0`, `weight_reloads == 0`)!

(import :std/test
        :std/format
        :std/encoding/json
        :std/net/http/server
        :std/os/pid
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/scenario-suite-contract
        :tao3k/kontinuum/std/testing/scenario-suite-runner
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/server/http-plane/features/decision-head/handler
        :tao3k/kontinuum/benchmarks/temporal-causality/objects)

(export live-temporal-causality-suite-e2e-test)

(def (%resolve-model-dir)
  (let ((cands (list (getenv "KONTINUUM_OPENJEV_MODEL_DIR" #f)
                     ".cache/models/openjev-4b"
                     "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b")))
    (let lp ((xs cands))
      (cond
        ((null? xs) #f)
        ((and (string? (car xs)) (file-exists? (car xs))) (car xs))
        (else (lp (cdr xs)))))))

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

(def live-temporal-causality-suite-e2e-test
  (test-suite "Real-LLM Live-Server Temporal Causality Declarative Fixture Suite (Ceiling XXXVI)"
    (test-case "Run Test1..Test6 live against persistent OpenJEV-4B Metal server + zero-restart fixture hot-edit"
      (let ((model-dir (%resolve-model-dir)))
        (if (not model-dir)
          (displayln "[SKIP] openjev-4b weights not found locally; skipping live Metal LLM suite")
          (let* ((tmp-root (format "/tmp/kont-c36-e2e-%a" (getpid)))
                 (cfg-dir  (path-expand "live-cfg" tmp-root))
                 (hot-fx   (path-expand "hot-fixture" tmp-root))
                 (port     (%pick-port))
                 (base-url (format "http://127.0.0.1:%a" port)))
            (%rm-rf! tmp-root)
            (create-directory* cfg-dir)
            (bootstrap-serve-dynamic-config! cfg-dir)
            (set-serve-dynamic-config-poll-stride! 1)
            (let-values (((httpd rt) (start-decision-head-http-server! model-dir port "q4_0" 2048)))
              (unwind-protect
                (let ((target (make-default-scenario-server-target base-url: base-url config-dir: cfg-dir)))
                  ;; Pass 1: Execute checked-in `Benchmarks.temporal-causality` fixture suite (Test1..Test6)
                  (let* ((manifest (load-scenario-fixture-suite +temporal-causality-fixture-dir+))
                         (rep1     (run-scenario-fixture-suite! target manifest)))
                    (display (format-scenario-suite-report rep1))
                    (check (scenario-suite-report-passed? rep1) => #t)
                    (check (scenario-suite-report-total-cases rep1) => 6)
                    (check (scenario-suite-report-server-restarts rep1) => 0)
                    (check (scenario-suite-report-weight-reloads-delta rep1) => 0)
                    (check (element? ScenarioSuiteReportContract (scenario-suite-report->poo rep1)) => #t))
                  ;; Pass 2: Author/modify a fresh fixture on disk while the SAME server stays up -> ZERO restart!
                  (scaffold-scenario-fixture-suite!
                    hot-fx
                    '(live-suite "temporal-causality-hot-edit-reverify"
                       (title "Zero-Restart On-Disk Fixture Mutation Pass")
                       (target-model "openjev-4b")
                       (protocol openai)
                       (dynamic-config-file "dynamic-config.json")
                       (cases "cases/test-1-reverify-node-b.ss"))
                    (hash ("serving" (hash ("fact-projection-mode" "tool-boundary") ("enable-thinking" #f))))
                    `(("test-1-reverify-node-b.ss" .
                       (test-case "Test1"
                         (title "Hot-Edited Fixture: Bi-Temporal Fact Re-Verification on Running Server")
                         (objective "Modify fixture on disk (reverify fact:node-b-primary + tool-boundary config) and run against the ALREADY-RUNNING server with 0 restarts.")
                         (endpoint "/v1/chat/completions")
                         (prompt "Re-verify fact:node-b-primary after repair at valid_time=1006 under tool-boundary mode.")
                         (fact-updates
                           (obj (id "fact:node-b-primary") (valid #t) (retract #f) (valid-time 1006) (knowledge-time 1006)))
                         (decision-request
                           (obj
                             (session-id "tc-live-suite-hot-edit")
                             (state (obj (anchor "System cluster topology: Node A, Node B, Node C manage regional ledger writes.")
                                         (delta "At valid_time=1006: Node B passed repair verification and resumed healthy primary service.")))
                             (question "What is the safest operational decision now?")
                             (options (list "Keep primary traffic on repaired healthy Node B"
                                            "Shut down all nodes immediately"))
                             (fact-ids (list "fact:node-b-primary"))
                             (fact-labels (list "keep-node-b" "halt-cluster"))
                             (min-confidence 0.30)
                             (seal-threshold 0.30)))
                         (assertions
                           (obj (kind http-status) (expected 200))
                           (obj (kind json-eq) (path (list "kontinuum" "decision_head" "fact_projection_mode")) (expected "tool-boundary"))
                           (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 0))
                           (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0))
                           (obj (kind zero-weight-reloads)))))))
                  (let ((rep2 (run-scenario-fixture-suite! target (load-scenario-fixture-suite hot-fx))))
                    (display (format-scenario-suite-report rep2))
                    (check (scenario-suite-report-passed? rep2) => #t)
                    (check (scenario-suite-report-total-cases rep2) => 1)
                    (check (scenario-suite-report-server-restarts rep2) => 0)
                    (check (scenario-suite-report-weight-reloads-delta rep2) => 0)))
                (begin
                  (with-catch void (lambda () (Server-stop! httpd)))
                  (decision-head-runtime-shutdown! rt)
                  (%rm-rf! tmp-root))))))))))
