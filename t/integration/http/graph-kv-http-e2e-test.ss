;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Live HTTP/1.1 TCP Loopback E2E Test for Kontinuum `/v1/graph-kv/*` Gateway.
;;; Uses ONLY official Gerbil v0.19 `:std/net/http/server`, `:std/net/http/client`,
;;; and `:std/net/address` (zero `curl` subprocesses, zero hardcoded ports, zero blind sleeps).
;;;
;;; Exercises real TCP sockets against:
;;;   - GET/POST /v1/graph-kv/epoch      (ingest, optimal_period, peer CAS claim/commit, compact)
;;;   - GET/POST /v1/graph-kv/consult    (verbatim marlin.search.v1.EvidenceFrontier JSON routing,
;;;                                       Scenario A TTL coalescer + fail-closed keepalive,
;;;                                       Scenario B Anti-LWW writeback + peer feedback read)
;;;   - POST     /v1/graph-kv/reconcile  (Tier 2 Lever B native C11 Arena + Radix custody + GPU fence)

(import :std/test
        :std/encoding/json
        :std/io
        :std/net/address
        :std/net/http/server
        (prefix-in (only-in :std/net/http/client
                            http-get
                            http-post
                            Request-status
                            Request-content
                            Request-close)
                   client-)
        :std/time/timeout
        :tao3k/kontinuum/server/http-gateway/http-json
        :tao3k/kontinuum/server/http-gateway/graph-kv-bridge-routes)

(export graph-kv-http-e2e-test)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (http-json-call-status method url (body-obj #f))
  (let ((req (if (string=? method "GET")
               (client-http-get url)
               (client-http-post url
                                 headers: '(("Content-Type" . "application/json"))
                                 body: (string->bytes (if body-obj (json->string body-obj) "{}"))))))
    (dynamic-wind
      (lambda () (void))
      (lambda ()
        (let* ((st (client-Request-status req))
               (raw (bytes->string (client-Request-content req)))
               (obj (string->json raw %json-opts)))
          (values st obj)))
      (lambda () (client-Request-close req)))))

(def (http-json-call method url (body-obj #f))
  (defvalues (st obj) (http-json-call-status method url body-obj))
  (unless (and (fx>= st 200) (fx< st 300))
    (error "HTTP request failed" method url st obj))
  obj)

(def (allocate-ephemeral-loopback-port)
  (let* ((probe (tcp-listen (InetAddress localhost4 0)))
         (port (InetAddress-port (ServerSocket-address probe))))
    (ServerSocket-close probe)
    port))

(def (wait-for-http-ready! base (max-attempts 50))
  (let ((url (string-append base "/v1/graph-kv/epoch")))
    (let lp ((i 0))
      (let ((ok? (with-catch
                   (lambda (_e) #f)
                   (lambda ()
                     (defvalues (st _obj) (http-json-call-status "GET" url))
                     (fx= st 200)))))
        (unless ok?
          (when (fx>= i max-attempts)
            (error "HTTP server did not become ready" url))
          (thread-sleep! 0.01)
          (lp (fx+ i 1)))))))

(def (with-graph-kv-http-server thunk)
  (let* ((port (allocate-ephemeral-loopback-port))
         (base (string-append "http://127.0.0.1:" (number->string port)))
         (scheduled-live-releases '())
         (cfg (make-graph-kv-gateway-config
                'e2e-shared-org
                64     ; hbm-capacity
                4096   ; slab-bytes
                300000 ; ttl-ms
                3      ; ttl-batch-target
                15000  ; ttl-max-wait-ms
                30000  ; ttl-keepalive-lead-ms
                #f)))
    (defvalues (h-epoch h-consult h-reconcile _bind-live!)
      (make-graph-kv-gateway
        cfg
        (lambda (sids)
          (set! scheduled-live-releases (append scheduled-live-releases sids)))))
    (let* ((mux (new-static-mux
                  path: "/v1/graph-kv/epoch" (new-closure-handler h-epoch)
                  path: "/v1/graph-kv/consult" (new-closure-handler h-consult)
                  path: "/v1/graph-kv/reconcile" (new-closure-handler h-reconcile)))
           (httpd (new-http-server
                    (ServerConfig
                      mux: mux
                      log: (make-quiet-http-log-sink)
                      listen: (list (InetAddress localhost4 port))
                      max-connections: 64
                      request-timeout: (IOTimeout 10)
                      response-timeout: (IOTimeout 10)))))
      (Server-start! httpd)
      (dynamic-wind
        (lambda () (wait-for-http-ready! base))
        (lambda () (thunk base (lambda () scheduled-live-releases)))
        (lambda () (Server-stop! httpd))))))

(def graph-kv-http-e2e-test
  (test-suite "HTTP/1.1 Loopback E2E: /v1/graph-kv/{epoch,consult,reconcile}"

    (test-case "Full Tier 0/1A/1B/2B wire contract + native C11 radix + fail-closed validation over real TCP sockets"
      (with-graph-kv-http-server
        (lambda (base get-live-releases)
          (let ((u-epoch (string-append base "/v1/graph-kv/epoch"))
                (u-consult (string-append base "/v1/graph-kv/consult"))
                (u-reconcile (string-append base "/v1/graph-kv/reconcile")))

            ;; 1. Tier 0: Optimal R* (valid + fail-closed missing params), Marlin ingest, Peer CAS
            (let ((opt (http-json-call "POST" u-epoch
                         (hash ("action" "optimal_period")
                               ("peers" 16)
                               ("backbone_tokens" 8000)
                               ("delta_scope_tokens" 20)))))
              (check (hash-get opt "optimal_period") => 7))
            (defvalues (bad-opt-st _bad-opt-body)
              (http-json-call-status "POST" u-epoch (hash ("action" "optimal_period"))))
            (check bad-opt-st => 400)

            (let ((ing (http-json-call "POST" u-epoch
                         (hash ("action" "ingest")
                               ("progressive_org" "* L0 Shared Org Backbone\n** WAIT task-99\n")
                               ("ready_tasks" (list "task-99"))
                               ("replace_backbone" #t)))))
              (check (hash-get ing "epoch") => 2))

            (let* ((c1 (http-json-call "POST" u-epoch
                         (hash ("action" "claim")
                               ("task_id" "task-99")
                               ("peer_id" "peer-alpha")
                               ("expected_epoch" 2))))
                   (c2 (http-json-call "POST" u-epoch
                         (hash ("action" "claim")
                               ("task_id" "task-99")
                               ("peer_id" "peer-beta")
                               ("expected_epoch" 2))))
                   (bad-cm (http-json-call "POST" u-epoch
                             (hash ("action" "commit")
                                   ("task_id" "task-99")
                                   ("peer_id" "peer-alpha")
                                   ("held_epoch" 2))))
                   (ok-cm (http-json-call "POST" u-epoch
                            (hash ("action" "commit")
                                  ("task_id" "task-99")
                                  ("peer_id" "peer-alpha")
                                  ("held_epoch" 3)))))
              (check (hash-get c1 "claimed") => #t)
              (check (hash-get c1 "epoch") => 3)
              (check (hash-get c2 "claimed") => #f)
              (check (hash-get bad-cm "committed") => #f)
              (check (hash-get ok-cm "committed") => #t))

            ;; 2. Tier 1B: Verbatim `marlin.search.v1.EvidenceFrontier` JSON routing
            ;; Fail-closed 400 on unrecognized capability (NEVER silently downgrade to bypass_m1!)
            (defvalues (bad-cap-st _bad-cap-body)
              (http-json-call-status "POST" u-consult
                (hash ("action" "route")
                      ("capability" "deep_code_audit_typo")
                      ("total_m1_claims" 4)
                      ("epistemic_status" "converged-evidence"))))
            (check bad-cap-st => 400)

            (let ((byp (http-json-call "POST" u-consult
                         (hash ("action" "route")
                               ("capability" "structural_local")
                               ("total_m1_claims" 4)
                               ("conflict_count" 0)
                               ("epistemic_status" "converged-evidence")
                               ("open_frontiers" '())
                               ("ambiguous_branches" '())
                               ("distilled_ready" #t))))
                  (aud-pre (http-json-call "POST" u-consult
                             (hash ("action" "route")
                                   ("capability" "deep_code_audit")
                                   ("total_m1_claims" 4)
                                   ("conflict_count" 0)
                                   ("epistemic_status" "converged-evidence")
                                   ("distilled_ready" #f))))
                  (aud-go (http-json-call "POST" u-consult
                            (hash ("action" "route")
                                  ("capability" "deep_code_audit")
                                  ("total_m1_claims" 4)
                                  ("reusable_claims" (list "m1-a" "m1-b"))
                                  ("conflict_count" 0)
                                  ("epistemic_status" "converged-evidence")
                                  ("distilled_ready" #t)
                                  ("focus_slices" (list "fn check_fence()"))
                                  ("raw_bytes" 20000)))))
              (check (hash-get byp "action") => "bypass_m1")
              (check (hash-get aud-pre "action") => "local_accumulate")
              (check (hash-get aud-go "action") => "consult_frontier")
              (let ((pkt (hash-get aud-go "distilled_packet")))
                (check (hash-table? pkt) => #t)
                (check (hash-get pkt "consult_epoch") => 2)
                (check (hash-get pkt "raw_bytes") => 20000)
                (check (< (hash-get pkt "distilled_bytes") 200) => #t)))

            ;; 3. Tier 1A: Scenario A TTL Window Coalescer + Fail-Closed Keepalive Pricing
            (defvalues (bad-ka-st _bad-ka-body)
              (http-json-call-status "POST" u-consult
                (hash ("action" "ttl_keepalive") ("now_ms" 290000))))
            (check bad-ka-st => 400)

            (let* ((t1 (http-json-call "POST" u-consult
                         (hash ("action" "ttl_enqueue") ("request_id" "r1") ("payload" "p1") ("now_ms" 10) ("urgent" #f))))
                   (t2 (http-json-call "POST" u-consult
                         (hash ("action" "ttl_enqueue") ("request_id" "r2") ("payload" "p2") ("now_ms" 50) ("urgent" #f))))
                   (t3 (http-json-call "POST" u-consult
                         (hash ("action" "ttl_enqueue") ("request_id" "r3") ("payload" "p3") ("now_ms" 100) ("urgent" #f))))
                   (ka (http-json-call "POST" u-consult
                         (hash ("action" "ttl_keepalive") ("now_ms" 290000) ("expected_calls" 2)
                               ("c_ping" 10) ("c_warm" 100) ("c_cold" 600))))
                   (ts (http-json-call "POST" u-consult (hash ("action" "ttl_stats")))))
              (check (hash-get t1 "action") => "enqueue_wait")
              (check (hash-get t2 "action") => "enqueue_wait")
              (check (hash-get t3 "action") => "flush_cold_window")
              (check (hash-get t3 "cold_writes_added") => 1)
              (check (hash-get t3 "warm_hits_added") => 2)
              (check (hash-get ka "action") => "send_keepalive")
              (check (hash-get ts "cold_writes") => 1)
              (check (hash-get ts "warm_hits") => 2)
              (check (hash-get ts "keepalive_pings") => 1))

            ;; 4. Tier 1B: Anti-LWW Frontier Feedback Writeback & Shared Peer Read
            (let* ((wb1 (http-json-call "POST" u-consult
                          (hash ("action" "writeback") ("consult_epoch" 2) ("finding_id" "f1")
                                ("claim_kind" "dusa-tier") ("target_key" "slab-free")
                                ("value" "fence-safe") ("oracle_verified" #t) ("provider" "deepseek"))))
                   (wb2 (http-json-call "POST" u-consult
                          (hash ("action" "writeback") ("consult_epoch" 2) ("finding_id" "f2")
                                ("claim_kind" "dusa-tier") ("target_key" "slab-free")
                                ("value" "contradicting-claim") ("oracle_verified" #t) ("provider" "frontier"))))
                   (wb-stale (http-json-call "POST" u-consult
                               (hash ("action" "writeback") ("consult_epoch" 1) ("finding_id" "f3")
                                     ("claim_kind" "audit-finding") ("target_key" "slab-free")
                                     ("value" "late") ("oracle_verified" #f) ("provider" "deepseek"))))
                   (fb (http-json-call "GET" u-consult)))
              (check (hash-get wb1 "tier") => "m1_verified_promoted")
              (check (hash-get wb2 "tier") => "epistemic_conflict")
              (check (hash-get wb-stale "tier") => "rejected_stale_epoch")
              (check (length (hash-get fb "m1_claims")) => 1)
              (check (length (hash-get fb "conflicts")) => 1))

            ;; 5. Tier 2 Lever B: Native C11 Arena + Radix Custody + GPU Fence over HTTP
            (http-json-call "POST" u-reconcile
              (hash ("action" "register_backbone") ("session_key" "bb")
                    ("tokens" (list "t0" "t1")) ("fact_keys" (list "file:bb.rs"))))
            (http-json-call "POST" u-reconcile
              (hash ("action" "fork_session") ("parent_key" "bb") ("child_key" "br-a")
                    ("extra_tokens" (list "a0" "a1")) ("extra_fact_keys" (list "claim:a"))))
            (http-json-call "POST" u-reconcile
              (hash ("action" "fork_session") ("parent_key" "bb") ("child_key" "br-b")
                    ("extra_tokens" (list "b0" "b1")) ("extra_fact_keys" (list "claim:b"))))
            ;; Fail-closed 400 on unknown session ticket submission
            (defvalues (bad-sess-st _bad-sess-body)
              (http-json-call-status "POST" u-reconcile
                (hash ("action" "submit_gpu_ticket") ("session_key" "nonexistent"))))
            (check bad-sess-st => 400)
            ;; Verify native C11 `kont_radix_t` hit BEFORE reclaim
            (let ((lu-before (http-json-call "POST" u-reconcile
                               (hash ("action" "lookup_radix") ("session_key" "br-a")))))
              (check (hash-get lu-before "hit") => #t))
            (http-json-call "POST" u-reconcile
              (hash ("action" "submit_gpu_ticket") ("session_key" "br-a")))
            (let* ((rec (http-json-call "POST" u-reconcile
                          (hash ("action" "reconcile")
                                ("invalidated_claims" (list "claim:a")))))
                   (ret (http-json-call "POST" u-reconcile
                          (hash ("action" "retire_gpu_ticket") ("session_key" "br-a"))))
                   (lu-after-a (http-json-call "POST" u-reconcile
                                 (hash ("action" "lookup_radix") ("session_key" "br-a"))))
                   (lu-after-b (http-json-call "POST" u-reconcile
                                 (hash ("action" "lookup_radix") ("session_key" "br-b"))))
                   (ep (http-json-call "GET" u-epoch))
                   (cst (hash-get ep "custody")))
              (check (hash-get rec "deferred_gpu_sessions") => '("br-a"))
              (check (hash-get rec "freed_slabs") => 0)
              (check (hash-get ret "reclaimed?") => #t)
              (check (hash-get ret "freed_slabs") => 2)
              ;; Fail-closed 400 on GPU ticket double-retire underflow (NEVER silently absorb!)
              (defvalues (underflow-st _underflow-body)
                (http-json-call-status "POST" u-reconcile
                  (hash ("action" "retire_gpu_ticket") ("session_key" "br-a"))))
              (check underflow-st => 400)
              ;; Native C11 `kont_radix_t`: br-a evicted, br-b preserved!
              (check (hash-get lu-after-a "hit") => #f)
              (check (hash-get lu-after-b "hit") => #t)
              (check (hash-get cst "shared_prefix_spared") => 2)
              (check (hash-get cst "radix_reclaims") => 1)
              (check (hash-get cst "radix_live_entries") => 2)
              ;; 2 backbone + 2 br-b private slabs still live = 4 C11 slabs!
              (check (hash-get cst "live_c11_blocks") => 4))

            ;; 6. Phase 2 Live GPU Session Binding -> Single-Writer Scheduler Callback
            (defvalues (bad-bind-st _bad-bind-body)
              (http-json-call-status "POST" u-reconcile
                (hash ("action" "bind_live_session") ("session_id" "") ("fact_keys" '()))))
            (check bad-bind-st => 400)
            (let* ((b1 (http-json-call "POST" u-reconcile
                         (hash ("action" "bind_live_session")
                               ("session_id" "live-metal-sess-alloc")
                               ("fact_keys" (list "src/allocator.rs" "claim:alloc")))))
                   (b2 (http-json-call "POST" u-reconcile
                         (hash ("action" "bind_live_session")
                               ("session_id" "live-metal-sess-parser")
                               ("fact_keys" (list "src/parser.rs" "claim:parser")))))
                   (rec-live (http-json-call "POST" u-reconcile
                               (hash ("action" "reconcile")
                                     ("structural_drifted" (list "src/allocator.rs")))))
                   (ep2 (http-json-call "GET" u-epoch)))
              (check (hash-get b1 "bound_fact_count") => 2)
              (check (hash-get b2 "bound_fact_count") => 2)
              ;; ONLY live-metal-sess-alloc is scheduled for single-writer scheduler release;
              ;; live-metal-sess-parser remains bound and resident!
              (check (hash-get rec-live "live_sessions_scheduled_release")
                     => '("live-metal-sess-alloc"))
              (check (get-live-releases) => '("live-metal-sess-alloc"))
              (check (hash-get (hash-get ep2 "custody") "live_bound_sessions") => 1))))))))
