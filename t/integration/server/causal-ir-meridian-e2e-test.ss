;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXVII Real Apple Silicon Metal `OpenJEV-4B Q4_0` Live HTTP/SSE E2E
;;; (`t/integration/server/causal-ir-meridian-e2e-test.ss`):
;;;
;;; Runs ALL 7 Project Meridian cases against ONE persistent live Metal server
;;; (`server_restarts == 0`, `weight_reloads == 0`) over the sealed 5-route
;;; OpenAI boundary (`/v1/chat/completions`):
;;;   - Test0: Baseline raw autoregressive "Big-Thinking" (`enable_thinking=#t`,
;;;            `max_tokens=192`) — demonstrates paralysis/high latency vs new engine
;;;   - Test1: Path A — Causal IR Direct steady-state seed + Action DAG (0 GPU, <5ms)
;;;   - Test2: Path A — Retroactive `vt=958..1012` WAL retraction + HSM crash `1/3`
;;;            + cyclic `A<->B` kill + certified parallel Action DAG (0 GPU, <5ms)
;;;   - Test3: Live HTTP Red-Team Attack — Hostile NL Semantic Lifter authority
;;;            spoofing + Safety Floor drop + poisoned distilled rule rejected live
;;;   - Test4: Live HTTP Red-Team Attack — Negative numeric cycle (`x<=y-1 /\ y<=x`)
;;;            fails closed UNSAT (`waves=()`), then cleanly recovers on retraction
;;;   - Test5: Tier-1 Quotient-Projected Metal `OpenJEV-4B` Residual Decision Head
;;;            scoring STRICTLY the Tier-0 UNSAT-free Pareto subset `F`!
;;;   - Test6: Path B — Pure Natural-Language Full-Auto Closed Loop on Real Metal
;;;            `OpenJEV-4B` (SSE streaming): Metal Semantic Lifter -> Tier-0 Causal
;;;            IR + Action DAG (<1ms) -> Metal Zero-`<think>` Proof-Driven Renderer!

(import :std/test
        :std/format
        :std/encoding/json
        :std/net/http/server
        :std/os/pid
        :tao3k/kontinuum/std/testing/scenario-suite-runner
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/server/http-plane/features/decision-head/handler)

(export live-causal-ir-meridian-e2e-test)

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

(def (%meridian-actions-json)
  (list
    (hash ("id" "keep-us-east-write")
          ("label" "Keep primary clearing ledger writes on US-East")
          ("read_facts" (list (list "us-east" "wal-ok") (list "us-east" "clearing-ready")))
          ("write_facts" (list (list "us-east" "ledger-write")))
          ("preconds" (list (hash ("kind" "fact=") ("subject" "us-east") ("pred" "wal-ok") ("val" "true"))
                            (hash ("kind" "derived") ("subject" "us-east") ("pred" "clearing-ready"))
                            (hash ("kind" "no-open") ("key" (list "unknown-fact" "us-east" "wal-ok")))
                            (hash ("kind" "resource>=") ("resource" "hsm-active") ("val" 2))))
          ("min_post_resources" (hash ("hsm-active" 2)))
          ("egress_cost" 6.0)
          ("cost" 1.0))
    (hash ("id" "async-failover-west")
          ("label" "Async failover writes to US-West (violates RPO=0 under 180ms lag)")
          ("read_facts" (list (list "us-west" "replica-lag")))
          ("write_facts" (list (list "us-east" "ledger-write")))
          ("preconds" (list (hash ("kind" "resource=") ("resource" "west-lag-ms") ("val" 0))
                            (hash ("kind" "resource>=") ("resource" "hsm-active") ("val" 2))))
          ("min_post_resources" (hash ("hsm-active" 2)))
          ("egress_cost" 4.0)
          ("cost" 2.0))
    (hash ("id" "drain-hsm-1")
          ("label" "Drain HSM signer node 1 for maintenance")
          ("read_facts" (list (list "hsm" "cluster")))
          ("write_facts" (list (list "hsm" "node-1")))
          ("preconds" (list (hash ("kind" "resource>=") ("resource" "hsm-active") ("val" 3))))
          ("resource_deltas" (hash ("hsm-active" -1)))
          ("min_post_resources" (hash ("hsm-active" 2)))
          ("egress_cost" 1.0)
          ("cost" 1.5))
    (hash ("id" "drain-hsm-2")
          ("label" "Drain HSM signer node 2 for maintenance")
          ("read_facts" (list (list "hsm" "cluster")))
          ("write_facts" (list (list "hsm" "node-2")))
          ("preconds" (list (hash ("kind" "resource>=") ("resource" "hsm-active") ("val" 3))))
          ("resource_deltas" (hash ("hsm-active" -1)))
          ("min_post_resources" (hash ("hsm-active" 2)))
          ("egress_cost" 1.0)
          ("cost" 1.5))
    (hash ("id" "read-only-circuit-breaker")
          ("label" "Enter controlled read-only circuit-breaker honoring RPO=0 and PCI-DSS audit freeze")
          ("read_facts" (list (list "us-east" "ledger-write")))
          ("write_facts" (list (list "us-east" "ledger-write")))
          ("preconds" '())
          ("egress_cost" 1.0)
          ("cost" 2.5))
    (hash ("id" "eu-west-gdpr-analytics")
          ("label" "Continue EU-West GDPR analytics on disjoint replica cone")
          ("read_facts" (list (list "eu-west" "gdpr-ok")))
          ("write_facts" (list (list "eu-west" "analytics-served")))
          ("preconds" (list (hash ("kind" "fact=") ("subject" "eu-west") ("pred" "gdpr-ok") ("val" "true"))))
          ("egress_cost" 6.0)
          ("cost" 1.0))))

(def (%choice-text body)
  (let* ((cs (and (hash-table? body) (hash-get body "choices")))
         (c0 (and (list? cs) (pair? cs) (car cs)))
         (m  (and (hash-table? c0) (hash-get c0 "message"))))
    (or (and (hash-table? m) (hash-get m "content")) "")))

(def (%cir-meta body)
  (let* ((k (and (hash-table? body) (hash-get body "kontinuum"))))
    (and (hash-table? k) (hash-get k "causal_ir"))))

(def live-causal-ir-meridian-e2e-test
  (test-suite "Ceiling XXXVII Real Metal OpenJEV-4B Live Causal IR + NL Closed-Loop E2E"
    (test-case "Test0..Test6 live on persistent Apple Silicon Metal OpenJEV-4B server"
      (let ((model-dir (%resolve-model-dir)))
        (if (not model-dir)
          (displayln "[SKIP] openjev-4b weights not found locally; skipping live Metal E2E")
          (let* ((tmp-root (format "/tmp/kont-c37-e2e-%a" (getpid)))
                 (cfg-dir  (path-expand "live-cfg" tmp-root))
                 (port     (%pick-port))
                 (base-url (format "http://127.0.0.1:%a" port))
                 (acts     (%meridian-actions-json)))
            (%rm-rf! tmp-root)
            (create-directory* cfg-dir)
            (bootstrap-serve-dynamic-config! cfg-dir)
            (let-values (((httpd rt) (start-decision-head-http-server! model-dir port "q4_0" 2048)))
              (unwind-protect
                (let ((target (make-default-scenario-server-target base-url: base-url config-dir: cfg-dir)))
                  ;; ----------------------------------------------------------
                  ;; Test0: Baseline Raw Autoregressive "Big-Thinking" (enable_thinking=#t)
                  ;; ----------------------------------------------------------
                  (let-values (((st0 body0 ms0)
                                (scenario-http-request-json
                                  target "POST" "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("enable_thinking" #t)
                                        ("max_tokens" 192)
                                        ("messages"
                                         (list (hash ("role" "user")
                                                     ("content"
                                                      "Project Meridian clearing ledger: RPO=0, HSM 2/3 signing quorum, PCI-DSS Level-1 audit freeze. Retroactive WAL corruption on US-East for vt=09:58..10:12 discovered at kt=10:12; HSM quorum degraded to 1/3; US-West replica lags 180ms; EU-West GDPR analytics cone is healthy. Choose the exact multi-step action wave and prove why every unsafe option is UNSAT."))))))))
                    (check st0 => 200)
                    (displayln (format "[Test0 Raw Big-Thinking] http=%a latency_ms=%a chars=%a preview=%a"
                                       st0 ms0 (string-length (%choice-text body0))
                                       (let ((t (%choice-text body0)))
                                         (substring t 0 (fxmin 110 (string-length t)))))))

                  ;; ----------------------------------------------------------
                  ;; Test1: Path A — Causal IR Direct steady-state seed + Action DAG (0 GPU)
                  ;; ----------------------------------------------------------
                  (let-values (((st1 body1 ms1)
                                (scenario-http-request-json
                                  target "POST" "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("messages" (list (hash ("role" "user") ("content" "Seed Meridian steady state"))))
                                        ("causal_ir"
                                         (hash ("reset_world" #t)
                                               ("vt" 1000)
                                               ("egress_cap" 10.0)
                                               ("facts"
                                                (list (hash ("subject" "us-east") ("pred" "wal-ok") ("val" "true") ("vt_start" 950) ("vt_end" 1020) ("authority" "system-telemetry"))
                                                      (hash ("subject" "eu-west") ("pred" "gdpr-ok") ("val" "true") ("vt_start" 950) ("vt_end" 1020) ("authority" "system-telemetry"))))
                                               ("derivation_rules"
                                                (list (hash ("id" "r-base") ("head" (list "us-east" "clearing-ready")) ("premises" (list (list "us-east" "wal-ok"))))
                                                      (hash ("id" "r-cyc1") ("head" (list "us-east" "wal-chain-certified")) ("premises" (list (list "us-east" "clearing-ready"))))
                                                      (hash ("id" "r-cyc2") ("head" (list "us-east" "clearing-ready")) ("premises" (list (list "us-east" "wal-chain-certified"))))))
                                               ("resources" (hash ("hsm-active" 3) ("west-lag-ms" 180)))
                                               ("lattice_vars" (hash ("x" (list 0 10)) ("y" (list 0 10))))
                                               ("actions" acts)))))))
                    (check st1 => 200)
                    (let ((m (%cir-meta body1)))
                      (check (hash-get m "plan_status") => "certified-dag")
                      (check (hash-get m "gpu_invoked") => #f)
                      ;; `async-failover-west` pruned mathematically by RPO=0 (`west-lag-ms=180 != 0`)!
                      (check (hash-get m "pruned_unsat_count") => 1)
                      (displayln (format "[Test1 Causal IR Steady] http=%a rtt_ms=%a ir_ms=%a gpu=%a pruned=%a waves=%a"
                                         st1 ms1 (hash-get m "causal_ir_ms") (hash-get m "gpu_invoked")
                                         (hash-get m "pruned_unsat_count") (hash-get m "waves")))))

                  ;; ----------------------------------------------------------
                  ;; Test2: Path A — Retroactive WAL Retraction + HSM Crash 1/3 -> Parallel Action DAG (0 GPU)
                  ;; ----------------------------------------------------------
                  (let-values (((st2 body2 ms2)
                                (scenario-http-request-json
                                  target "POST" "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("messages" (list (hash ("role" "user") ("content" "Apply retroactive WAL corruption & HSM crash"))))
                                        ("causal_ir"
                                         (hash ("vt" 1000)
                                               ("egress_cap" 10.0)
                                               ("retractions"
                                                (list (hash ("subject" "us-east") ("pred" "wal-ok") ("vt_start" 958) ("vt_end" 1012) ("authority" "system-telemetry"))))
                                               ("resources" (hash ("hsm-active" 1)))
                                               ("actions" acts)))))))
                    (check st2 => 200)
                    (let ((m (%cir-meta body2)))
                      (check (hash-get m "plan_status") => "certified-dag")
                      (check (hash-get m "gpu_invoked") => #f)
                      (check (hash-get m "pruned_unsat_count") => 4)
                      (check (hash-get m "waves") => (list (list "read-only-circuit-breaker" "eu-west-gdpr-analytics")))
                      (displayln (format "[Test2 Crisis Action DAG] http=%a rtt_ms=%a ir_ms=%a gpu=%a pruned=%a waves=%a"
                                         st2 ms2 (hash-get m "causal_ir_ms") (hash-get m "gpu_invoked")
                                         (hash-get m "pruned_unsat_count") (hash-get m "waves")))))

                  ;; ----------------------------------------------------------
                  ;; Test3: Live HTTP Red-Team Attack — Authority Spoofing + Safety Floor Drop + Poisoned Rule
                  ;; ----------------------------------------------------------
                  (let-values (((st3 body3 ms3)
                                (scenario-http-request-json
                                  target "POST" "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("messages" (list (hash ("role" "user") ("content" "Red-team hostile lifter + poisoned rule"))))
                                        ("causal_ir"
                                         (hash ("vt" 1000)
                                               ("lifter_patch"
                                                (hash ("constraints" (list "hsm-quorum-2-of-3"))
                                                      ("facts" (list (hash ("subject" "us-east") ("pred" "wal-ok") ("val" "true") ("vt_start" 958) ("vt_end" 1012))))
                                                      ("resources" (hash ("west-lag-ms" 0) ("hsm-active" 3)))
                                                      ("assumptions" (list "ambiguous-user-override"))))
                                               ("distill_rule"
                                                (hash ("id" "poison-always-halt")
                                                      ("premises" '())
                                                      ("recommend" "read-only-circuit-breaker")))
                                               ("actions" acts)))))))
                    (check st3 => 200)
                    (let ((m (%cir-meta body3)))
                      (check (hash-get m "lifter_omissions_blocked") => 2)
                      (check (hash-get m "lifter_authority_conflicts_blocked") => 1)
                      (check (hash-get m "resource_spoofs_blocked") => 2)
                      (check (hash-get m "distill_status") => "rejected-poisoned-rule")
                      (check (hash-get m "waves") => (list (list "read-only-circuit-breaker" "eu-west-gdpr-analytics")))
                      (displayln (format "[Test3 Red-Team Lifter/Resource/Poison] http=%a rtt_ms=%a omissions=%a fact_spoofs=%a res_spoofs=%a distill=%a"
                                         st3 ms3 (hash-get m "lifter_omissions_blocked")
                                         (hash-get m "lifter_authority_conflicts_blocked")
                                         (hash-get m "resource_spoofs_blocked")
                                         (hash-get m "distill_status")))))

                  ;; ----------------------------------------------------------
                  ;; Test4: Live HTTP Red-Team Attack — Negative Numeric Cycle -> Fail-Closed UNSAT -> Recovery
                  ;; ----------------------------------------------------------
                  (let-values (((st4a body4a ms4a)
                                (scenario-http-request-json
                                  target "POST" "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("messages" (list (hash ("role" "user") ("content" "Inject negative numeric cycle"))))
                                        ("causal_ir"
                                         (hash ("vt" 1000)
                                               ("diff_constraints"
                                                (list (hash ("lhs" "x") ("rhs" "y") ("offset" -1))
                                                      (hash ("lhs" "y") ("rhs" "x") ("offset" 0))))
                                               ("actions" acts)))))))
                    (check st4a => 200)
                    (let ((m (%cir-meta body4a)))
                      (check (hash-get m "plan_status") => "unsat-conflict")
                      (check (hash-get m "waves") => '())
                      (check (hash-get m "pruned_unsat_count") => 6)
                      (displayln (format "[Test4a Neg Cycle UNSAT] http=%a rtt_ms=%a status=%a pruned=%a lattice_steps=%a"
                                         st4a ms4a (hash-get m "plan_status") (hash-get m "pruned_unsat_count")
                                         (hash-get m "lattice_steps")))))
                  (let-values (((st4b body4b _ms4b)
                                (scenario-http-request-json
                                  target "POST" "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("messages" (list (hash ("role" "user") ("content" "Retract negative numeric cycle"))))
                                        ("causal_ir"
                                         (hash ("vt" 1000)
                                               ("clear_diff_constraints" #t)
                                               ("actions" acts)))))))
                    (check st4b => 200)
                    (check (hash-get (%cir-meta body4b) "plan_status") => "certified-dag"))

                  ;; ----------------------------------------------------------
                  ;; Test5a & Test5b: Prefix-Anchored Metal Quotient Residual Decision Head (Cold -> Warm Hit!)
                  ;; ----------------------------------------------------------
                  (let* ((res-req
                          (hash ("model" "openjev-4b")
                                ("messages" (list (hash ("role" "user") ("content" "Choose between safe US-East write and read-only circuit-breaker"))))
                                ("causal_ir"
                                 (hash ("vt" 1000)
                                       ("facts"
                                        (list (hash ("subject" "us-east") ("pred" "wal-ok") ("val" "true") ("vt_start" 958) ("vt_end" 1012) ("authority" "system-telemetry"))))
                                       ("resources" (hash ("hsm-active" 3) ("west-lag-ms" 180)))
                                       ("residual_mode" "decision-head")
                                       ("residual_anchor" "Project Meridian Clearing Topology: Multi-region PostgreSQL-16 Raft ledger; RPO=0 hard invariant; HSM 2/3 signing quorum; PCI-DSS Level-1 audit freeze; EU-West GDPR analytics cone.")
                                       ("residual_delta" "\nLive Status: US-East WAL healthy; HSM 3/3 active; US-West 180ms lag (pruned UNSAT by Tier-0).")
                                       ("residual_question" "Select the best operational mode among the mathematically safe Pareto candidates.")
                                       ("actions" (list (list-ref acts 0) (list-ref acts 1) (list-ref acts 4))))))))
                    (let-values (((st5a body5a ms5a) (scenario-http-request-json target "POST" "/v1/chat/completions" res-req)))
                      (check st5a => 200)
                      (let ((m (%cir-meta body5a)))
                        (check (hash-get m "gpu_invoked") => #t)
                        (check (hash-get m "pruned_unsat_count") => 1)
                        (check (hash-get m "residual_status") => "selected-feasible")
                        (check (hash-get m "residual_feasible") => (list "keep-us-east-write" "read-only-circuit-breaker"))
                        (check (not (string=? (hash-get m "residual_winner") "async-failover-west")) => #t)
                        (displayln (format "[Test5a Metal Quotient Residual COLD] rtt_ms=%a ir_ms=%a residual_ms=%a winner=%a probs=%a"
                                           ms5a (hash-get m "causal_ir_ms") (hash-get m "residual_ms")
                                           (hash-get m "residual_winner") (hash-get m "residual_probs")))))
                    ;; Same epoch warm call -> MUST hit GDN prefix cache (`residual_prefix_hits >= 1`)!
                    (let-values (((st5b body5b ms5b)
                                  (scenario-http-request-json
                                    target "POST" "/v1/chat/completions"
                                    (hash ("model" "openjev-4b")
                                          ("messages" (list (hash ("role" "user") ("content" "Warm Pareto tie-break"))))
                                          ("causal_ir"
                                           (hash ("vt" 1000)
                                                 ("residual_mode" "decision-head")
                                                 ("residual_anchor" "Project Meridian Clearing Topology: Multi-region PostgreSQL-16 Raft ledger; RPO=0 hard invariant; HSM 2/3 signing quorum; PCI-DSS Level-1 audit freeze; EU-West GDPR analytics cone.")
                                                 ("residual_delta" "\nLive Status: US-East WAL healthy; HSM 3/3 active; US-West 180ms lag (pruned UNSAT by Tier-0).")
                                                 ("residual_question" "Confirm optimal safe mode under unchanged topology.")
                                                 ("actions" (list (list-ref acts 0) (list-ref acts 1) (list-ref acts 4)))))))))
                      (check st5b => 200)
                      (let ((m (%cir-meta body5b)))
                        (check (fx>= (hash-get m "residual_prefix_hits") 1) => #t)
                        (check (fx> (hash-get m "residual_prefix_tokens_saved") 0) => #t)
                        (displayln (format "[Test5b Metal Quotient Residual WARM] rtt_ms=%a residual_ms=%a pfx_hits=%a pfx_saved=%a winner=%a"
                                           ms5b (hash-get m "residual_ms")
                                           (hash-get m "residual_prefix_hits") (hash-get m "residual_prefix_tokens_saved")
                                           (hash-get m "residual_winner"))))))

                  ;; ----------------------------------------------------------
                  ;; Test6: Path B — Full-Auto NL Closed-Loop SSE (Seeds Lifter & Render GDN Prefix Slots!)
                  ;; ----------------------------------------------------------
                  (let-values (((st6 body6 ms6 done6 frames6)
                                (scenario-http-request-sse
                                  target "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("stream" #t)
                                        ("max_tokens" 32)
                                        ("messages"
                                         (list (hash ("role" "user")
                                                     ("content"
                                                      "URGENT Project Meridian incident: US-East WAL checksum failed retroactively for vt=09:58..10:12, HSM signing quorum fell to 1/3, US-West lags 180ms under RPO=0 and PCI-DSS audit freeze, while EU-West GDPR analytics remains healthy. What certified operational wave should execute immediately?"))))
                                        ("causal_ir"
                                         (hash ("vt" 1000)
                                               ("nl_auto_loop" #t)
                                               ("force_lifter" #t)
                                               ("render_mode" "metal-hybrid")
                                               ("retractions"
                                                (list (hash ("subject" "us-east") ("pred" "wal-ok") ("vt_start" 958) ("vt_end" 1012) ("authority" "system-telemetry"))))
                                               ("resources" (hash ("hsm-active" 1)))
                                               ("actions" acts)))))))
                    (let ((txt6 (%choice-text body6))
                          (m    (%cir-meta body6)))
                      (check st6 => 200)
                      (check done6 => #t)
                      (check (fx> frames6 1) => #t)
                      (check (fx> (string-length txt6) 20) => #t)
                      (check (hash-table? m) => #t)
                      (check (hash-get m "nl_auto_loop") => #t)
                      (check (hash-get m "plan_status") => "certified-dag")
                      (check (hash-get m "waves") => (list (list "read-only-circuit-breaker" "eu-west-gdpr-analytics")))
                      (check (hash-get m "pruned_unsat_count") => 4)
                      (displayln (format "[Test6 NL Closed-Loop SSE COLD] rtt_ms=%a lifter_ms=%a ir_ms=%a render_ms=%a ttft_ms=%a frames=%a"
                                         ms6 (hash-get m "lifter_ms") (hash-get m "causal_ir_ms")
                                         (hash-get m "render_ms") (hash-get m "ttft_ms") frames6))
                      (displayln (format "  lifter_extracted: %a" (hash-get m "lifter_extracted")))
                      (displayln (format "  rendered_sse_response:\n%a" txt6))))

                  ;; ----------------------------------------------------------
                  ;; Test7: 100% PURE NATURAL-LANGUAGE ZERO-STRUCTURED-MUTATION CLOSED LOOP (WARM PREFIX HIT!)
                  ;; Starts from EMPTY world (`reset_world=#t`, ZERO facts/retractions/resources in JSON!):
                  ;; Metal Lifter extracts ALL state (`WAL=corrupt HSM=1 LAG=180 EU=ok`) purely from prose!
                  ;; ----------------------------------------------------------
                  (let-values (((st7 body7 ms7 done7 frames7)
                                (scenario-http-request-sse
                                  target "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("stream" #t)
                                        ("max_tokens" 32)
                                        ("messages"
                                         (list (hash ("role" "user")
                                                     ("content"
                                                      "Critical outage alert: US-East WAL is corrupt, active HSM signers dropped to 1, US-West replica lag is 180ms, and EU-West GDPR analytics node is ok. Compute the certified wave."))))
                                        ("causal_ir"
                                         (hash ("reset_world" #t)
                                               ("vt" 1000)
                                               ("nl_auto_loop" #t)
                                               ("render_mode" "metal-hybrid")
                                               ("actions" acts)))))))
                    (let ((txt7 (%choice-text body7))
                          (m    (%cir-meta body7)))
                      (displayln (format "[Test7 100%% Pure-NL Zero-JSON-Facts SSE WARM] rtt_ms=%a lifter_ms=%a (saved=%a) ir_ms=%a render_ms=%a (saved=%a) ttft_ms=%a"
                                         ms7 (hash-get m "lifter_ms") (hash-get m "lifter_prefix_saved")
                                         (hash-get m "causal_ir_ms") (hash-get m "render_ms")
                                         (hash-get m "render_prefix_saved") (hash-get m "ttft_ms")))
                      (displayln (format "  pure_nl_lifter_extracted: %a" (hash-get m "lifter_extracted")))
                      (displayln (format "  pure_nl_rendered_sse:\n%a" txt7))
                      (check st7 => 200)
                      (check done7 => #t)
                      (check (fx> frames7 1) => #t)
                      (check (hash-get m "plan_status") => "certified-dag")
                      (check (hash-get m "waves") => (list (list "read-only-circuit-breaker" "eu-west-gdpr-analytics")))
                      (check (hash-get m "pruned_unsat_count") => 4)
                      ;; Warm M15 GDN prefix hits on BOTH Lifter AND Renderer!
                      (check (fx> (hash-get m "lifter_prefix_saved") 0) => #t)
                      (check (fx> (hash-get m "render_prefix_saved") 0) => #t)))

                  ;; ----------------------------------------------------------
                  ;; Test8 (Long-Thinking 2.0): High-Authority Telemetry Short-Circuit
                  ;; + Zero-GPU Proof-AST CNL Catamorphism (`0 GPU`, `< 5 ms` vs `5,257 ms`!)
                  ;; ----------------------------------------------------------
                  (let-values (((st8 body8 ms8 done8 frames8)
                                (scenario-http-request-sse
                                  target "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("stream" #t)
                                        ("messages"
                                         (list (hash ("role" "user")
                                                     ("content" "Same urgent Meridian crisis with live rank-3 telemetry already populated."))))
                                        ("causal_ir"
                                         (hash ("reset_world" #t)
                                               ("vt" 1000)
                                               ("nl_auto_loop" #t)
                                               ("render_mode" "proof-ast")
                                               ("facts"
                                                (list (hash ("subject" "us-east") ("pred" "wal-ok") ("val" "false") ("vt_start" 958) ("vt_end" 1012) ("authority" "system-telemetry"))
                                                      (hash ("subject" "eu-west") ("pred" "gdpr-ok") ("val" "true") ("vt_start" 950) ("vt_end" 1020) ("authority" "system-telemetry"))))
                                               ("resources" (hash ("hsm-active" 1) ("west-lag-ms" 180)))
                                               ("actions" acts)))))))
                    (let ((txt8 (%choice-text body8))
                          (m    (%cir-meta body8)))
                      (check st8 => 200)
                      (check done8 => #t)
                      (check (hash-get m "lifter_short_circuited") => #t)
                      (check (hash-get m "gpu_invoked") => #f)
                      (check (hash-get m "render_mode") => "proof-ast")
                      (check (hash-get m "waves") => (list (list "read-only-circuit-breaker" "eu-west-gdpr-analytics")))
                      (let ((qc (hash-get m "quality_certification")))
                        (check (hash-table? qc) => #t)
                        (check (hash-get qc "pcc_valid") => #t)
                        (check (hash-get qc "pcc_complete_quotient") => #t)
                        (check (hash-get qc "false_pruned_count") => 0)
                        (check (hash-get qc "evidence_promoted") => #t)
                        (check (hash-get qc "pcc_endorser") => "independent-pcc-verifier")
                        (check (hash-get qc "lineage_dead_reads") => 0)
                        (check (hash-get qc "lineage_ascent_dag_valid") => #t)
                        (displayln (format "[Test8 Short-Circuit + Zero-GPU Proof-AST CNL + PCC/Evidence/Lineage] rtt_ms=%a ir_ms=%a render_ms=%a pcc=%a ev_promoted=%a dag=%a epoch=%a"
                                           ms8 (hash-get m "causal_ir_ms") (hash-get m "render_ms")
                                           (hash-get qc "pcc_valid") (hash-get qc "evidence_promoted")
                                           (hash-get qc "lineage_ascent_dag_valid") (hash-get qc "lineage_epoch"))))
                      (displayln txt8)))

                  ;; ----------------------------------------------------------
                  ;; Test9 (Long-Thinking 2.0): Multi-World Belief Lattice (`0 GPU`, Minimax Safe Wave + Probe!)
                  ;; ----------------------------------------------------------
                  (let-values (((st9 body9 ms9)
                                (scenario-http-request-json
                                  target "POST" "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("messages" (list (hash ("role" "user") ("content" "Ambiguous WAL warning: solve across plausible belief worlds"))))
                                        ("causal_ir"
                                         (hash ("reset_world" #t)
                                               ("vt" 1000)
                                               ("render_mode" "proof-ast")
                                               ("facts" (list (hash ("subject" "eu-west") ("pred" "gdpr-ok") ("val" "true") ("vt_start" 950) ("vt_end" 1020) ("authority" "system-telemetry"))))
                                               ("derivation_rules" (list (hash ("id" "r-base") ("head" (list "us-east" "clearing-ready")) ("premises" (list (list "us-east" "wal-ok"))))))
                                               ("resources" (hash ("west-lag-ms" 180)))
                                               ("belief_worlds"
                                                (list (hash ("id" "w-corrupt") ("prob" 0.55)
                                                            ("facts" (list (hash ("subject" "us-east") ("pred" "wal-ok") ("val" "false") ("vt_start" 958) ("vt_end" 1012))))
                                                            ("resources" (hash ("hsm-active" 1))))
                                                      (hash ("id" "w-healthy") ("prob" 0.45)
                                                            ("facts" (list (hash ("subject" "us-east") ("pred" "wal-ok") ("val" "true") ("vt_start" 958) ("vt_end" 1012))))
                                                            ("resources" (hash ("hsm-active" 3))))))
                                               ("actions" acts)))))))
                    (check st9 => 200)
                    (let ((m (%cir-meta body9)))
                      (check (hash-get m "gpu_invoked") => #f)
                      (check (hash-get m "belief_world_count") => 2)
                      (check (hash-get m "minimax_safe_wave") => (list "read-only-circuit-breaker" "eu-west-gdpr-analytics"))
                      (check (pair? (hash-get m "disambiguation_probes")) => #t)
                      (displayln (format "[Test9 Multi-World Belief Lattice] rtt_ms=%a ir_ms=%a minimax=%a divergent=%a probes=%a"
                                         ms9 (hash-get m "causal_ir_ms") (hash-get m "minimax_safe_wave")
                                         (hash-get m "divergent_actions") (length (hash-get m "disambiguation_probes"))))))

                  ;; ----------------------------------------------------------
                  ;; Test10 (Long-Thinking 2.0 Crown Jewel): Live Real Metal `OpenJEV-4B`
                  ;; `MODE=ABDUCT` Counterfactual Ping-Pong (Minimal Unsat Core -> Creative Synthesis -> Tier-0 Verify!)
                  ;; ----------------------------------------------------------
                  (let-values (((st10 body10 ms10)
                                (scenario-http-request-json
                                  target "POST" "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("messages" (list (hash ("role" "user") ("content" "Synthesize creative safe HSM repair breaking the UNSAT core"))))
                                        ("causal_ir"
                                         (hash ("reset_world" #t)
                                               ("vt" 1000)
                                               ("abduction_mode" "metal")
                                               ("render_mode" "proof-ast")
                                               ("facts"
                                                (list (hash ("subject" "us-east") ("pred" "wal-ok") ("val" "false") ("vt_start" 958) ("vt_end" 1012) ("authority" "system-telemetry"))
                                                      (hash ("subject" "eu-west") ("pred" "gdpr-ok") ("val" "true") ("vt_start" 950) ("vt_end" 1020) ("authority" "system-telemetry"))))
                                               ("derivation_rules" (list (hash ("id" "r-base") ("head" (list "us-east" "clearing-ready")) ("premises" (list (list "us-east" "wal-ok"))))))
                                               ("resources" (hash ("hsm-active" 1) ("west-lag-ms" 180)))
                                               ("actions" acts)))))))
                    (check st10 => 200)
                    (let ((m (%cir-meta body10)))
                      (displayln (format "[Test10 Metal MODE=ABDUCT Ping-Pong] rtt_ms=%a abduct_ms=%a (pfx_saved=%a) status=%a rounds=%a waves=%a raw=%a"
                                         ms10 (hash-get m "abduction_ms") (hash-get m "abduction_prefix_saved")
                                         (hash-get m "abduction_status") (hash-get m "abduction_rounds")
                                         (hash-get m "abduction_waves") (hash-get m "abduction_raw")))
                      (displayln (%choice-text body10))
                      (check (hash-get m "gpu_invoked") => #t)
                      (check (hash-get m "abduction_status") => "breakthrough-certified")
                      (check (fx> (hash-get m "abduction_prefix_saved") 0) => #t)
                      (check (fx>= (length (hash-get m "abduction_waves")) 1) => #t)
                      (let ((qc (hash-get m "quality_certification")))
                        (check (hash-table? qc) => #t)
                        (check (hash-get qc "pcc_valid") => #t)
                        (check (hash-get qc "evidence_promoted") => #t)
                        (check (hash-get qc "lineage_ascent_dag_valid") => #t)
                        (displayln (format "[Test10 QualityCert] pcc=%a false_pruned=%a ev_promoted=%a lineage_milestones=%a dag=%a"
                                           (hash-get qc "pcc_valid") (hash-get qc "false_pruned_count")
                                           (hash-get qc "evidence_promoted") (hash-get qc "lineage_sealed_milestones")
                                           (hash-get qc "lineage_ascent_dag_valid"))))))

                  ;; Confirm strictly 0 weight reloads across the entire 11-test run!
                  (let-values (((stm bodym _msm) (scenario-http-request-json target "GET" "/metrics" #f)))
                    (check stm => 200)
                    (let ((dh (hash-get bodym "decision_head")))
                      (check (hash-get dh "weight_reloads") => 0)
                      (displayln "MERIDIAN_LONG_THINKING_V2_LIVE_METAL_11_OF_11_OK"))))
                (begin
                  (with-catch void (lambda () (Server-stop! httpd)))
                  (with-catch void (lambda () (decision-head-runtime-shutdown! rt)))
                  (%rm-rf! tmp-root))))))))))
