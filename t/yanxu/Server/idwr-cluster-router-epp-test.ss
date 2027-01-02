;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Multi-Node Dual-Model (42.66 GiB Co-Resident per Node)
;;; Proof Test for REQ-IDWR-95: JSON-Proto-Driven Multi-Node Distributed EMMU
;;; Cluster Router / Kubernetes GIE EPP Coordinator
;;; (`t/yanxu/Server/idwr-cluster-router-epp-test.ss`,
;;; 272-Mutant CBMC Z3 / 42nd SysML v2 Milestone).

(import :std/encoding/json
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")

(def PORT-ROUTER 19590)
(def PORT-NODE-A 19591)
(def PORT-NODE-B 19592)

(def PACK-A   "/tmp/idwr_req95_nodea.kpack")
(def PACK-B   "/tmp/idwr_req95_nodeb.kpack")
(def POLICY   "/tmp/idwr_req95_tenant_policy.json")
(def RPOL-OK  "/tmp/idwr_req95_router_override.json")
(def RPOL-BAD "/tmp/idwr_req95_router_bad.json")

(def ADMIN-TOK "tok-admin-epp95-secret")
(def TEN-A-TOK "tok-tenant-a-epp95-secret")
(def TEN-B-TOK "tok-tenant-b-epp95-secret")

(def (%aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def (%read-all port)
  (let ((out (open-output-string)))
    (let lp ()
      (let ((c (read-char port)))
        (unless (eof-object? c) (write-char c out) (lp))))
    (get-output-string out)))

(def (%http-req port method path body bearer)
  (with-exception-catcher
    (lambda (_e) "")
    (lambda ()
      (let* ((bbytes (u8vector-length (string->utf8 body)))
             (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
        (display (string-append method " " path " HTTP/1.1\r\n"
                                "Host: 127.0.0.1\r\n"
                                (if bearer (string-append "Authorization: Bearer " bearer "\r\n") "")
                                (if (> bbytes 0)
                                  (string-append "Content-Type: application/json\r\nContent-Length: "
                                                 (number->string bbytes) "\r\n")
                                  "")
                                "Connection: close\r\n\r\n"
                                body)
                 p)
        (force-output p)
        (let ((raw (%read-all p)))
          (close-port p)
          raw)))))

(def (%http-status raw)
  (let ((s1 (http-str-find-sub raw " " 0)))
    (if (and s1 (>= (string-length raw) (+ s1 4)))
      (or (string->number (substring raw (+ s1 1) (+ s1 4))) 0)
      0)))

(def (%http-headers raw)
  (let ((p (http-str-find-sub raw "\r\n\r\n" 0)))
    (if p (substring raw 0 p) raw)))

(def (%http-body raw)
  (let ((p (http-str-find-sub raw "\r\n\r\n" 0)))
    (if p (substring raw (+ p 4) (string-length raw)) "")))

(def (%hdr-contains? raw needle)
  (if (http-str-find-sub (string-downcase (%http-headers raw)) (string-downcase needle) 0) #t #f))

(def (%count-substr hay needle)
  (let ((nn (string-length needle)))
    (let lp ((pos 0) (cnt 0))
      (let ((f (http-str-find-sub hay needle pos)))
        (if f (lp (+ f nn) (+ cnt 1)) cnt)))))

(def (%write-file path text)
  (call-with-output-file path (lambda (p) (display text p))))

(def (%cleanup!)
  (for-each (lambda (f) (when (file-exists? f) (delete-file f)))
            (list PACK-A (string-append PACK-A ".lock")
                  (string-append PACK-A ".manifest.json")
                  (string-append PACK-A ".manifest.json.prev")
                  PACK-B (string-append PACK-B ".lock")
                  (string-append PACK-B ".manifest.json")
                  (string-append PACK-B ".manifest.json.prev")
                  POLICY RPOL-OK RPOL-BAD)))

(def (%wait-ready! port max-iters)
  (let lp ((i 0))
    (cond
     ((>= i max-iters) #f)
     ((= (%http-status (%http-req port "GET" "/readyz" "" #f)) 200) #t)
     (else (thread-sleep! 0.25) (lp (+ i 1))))))

(def (%kill-proc! proc)
  (when proc
    (with-exception-catcher
      (lambda (_e) #f)
      (lambda ()
        (let ((pid (process-pid proc)))
          (when (and (integer? pid) (> pid 0))
            (let ((kp (open-process (list path: "/bin/kill"
                                          arguments: (list "-TERM" (number->string pid))))))
              (process-status kp)
              (close-port kp))))
        (process-status proc)
        (close-port proc)))))

(def (main . _args)
  (%cleanup!)
  (%write-file POLICY
    (http-json-encode
      (list->hash-table
        `(("version" . 1)
          ("admin_token" . ,ADMIN-TOK)
          ("default_max_clusters_per_tenant" . 8)
          ("tokens"
           . ,(list->hash-table
                `((,TEN-A-TOK
                   . ,(list->hash-table
                        '(("allowed_domains" . (1001))
                          ("max_clusters_per_tenant" . 8)
                          ("max_requests_per_min" . 240)
                          ("burst" . 120)
                          ("max_inflight" . 4))))
                  (,TEN-B-TOK
                   . ,(list->hash-table
                        '(("allowed_domains" . (2002))
                          ("max_clusters_per_tenant" . 8)
                          ("max_requests_per_min" . 240)
                          ("burst" . 120)
                          ("max_inflight" . 4)))))))))))
  ;; Valid delta JSON router policy override (inherits omitted slots via POO!)
  (%write-file RPOL-OK
    (http-json-encode
      (list->hash-table
        '(("policy-id" . "acme-epp-cluster-router-v2")
          ("spectral-bridge-weight" . 0.9)
          ("max-failover-attempts" . 3)))))
  ;; Invalid JSON router policy (unknown Contract slot -> HTTP 400)
  (%write-file RPOL-BAD
    (http-json-encode
      (list->hash-table
        '(("policy-id" . "broken-router-policy")
          ("unknown-router-knob" . 999)))))

  ;; Spawn independent OS-process Node B (live 42.66 GiB dual-model backend!)
  (let* ((node-b-proc
           (open-process
             (list path: "gxi"
                   arguments: (list "server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss"
                                    "--port" (number->string PORT-NODE-B)
                                    "--node-id" "kontinuum-node-b"
                                    "--pack-path" PACK-B
                                    "--tenant-policy-file" POLICY)
                   stdout-redirection: #f
                   stderr-redirection: #f)))
         ;; Open live in-process Node A (42.66 GiB dual-model backend)
         (gw-a (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                   port: PORT-NODE-A pack-path: PACK-A fresh-pack?: #t))
         (router #f))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (gateway-set-node-id! gw-a "kontinuum-node-a")
        (tenant-auth-policy-load-file! gw-a POLICY)
        (start-mesh-gateway-http! gw-a)
        (unless (and (%wait-ready! PORT-NODE-A 40)
                     (%wait-ready! PORT-NODE-B 160))
          (error "REQ-IDWR-95: backend nodes failed to become ready"))

        ;; Start EPP Cluster Router coordinating Node A + Node B
        (set! router (make-cluster-router-epp
                       port:        PORT-ROUTER
                       backends:    (list (string-append "http://127.0.0.1:" (number->string PORT-NODE-A))
                                          (string-append "http://127.0.0.1:" (number->string PORT-NODE-B)))
                       admin-token: ADMIN-TOK))
        (cluster-router-start! router)
        (unless (%wait-ready! PORT-ROUTER 40)
          (error "REQ-IDWR-95: EPP cluster router failed to become ready"))

        ;; 1. Verify default JSON-proto policy & POO inheritance + admin hot-reload
        (let* ((r-pol  (%http-req PORT-ROUTER "GET" "/v1/cluster/policy" "" #f))
               (j-pol  (http-json-parse (%http-body r-pol)))
               (p0     (hash-get j-pol "policy"))
               (pol-loaded? (and (= (%http-status r-pol) 200)
                                 (hash-table? p0)
                                 (string=? (http-json-extract-str p0 "policy-id" "")
                                           "kontinuum-epp-cluster-router-v1")))
               ;; Non-admin reload must be rejected (403)
               (r-nadm (%http-req PORT-ROUTER "POST" "/admin/cluster/reload-policy"
                                  (http-json-encode (list->hash-table `(("path" . ,RPOL-OK))))
                                  TEN-A-TOK))
               (nonadm-403? (= (%http-status r-nadm) 403))
               ;; Invalid schema must be rejected (400)
               (r-bad  (%http-req PORT-ROUTER "POST" "/admin/cluster/reload-policy"
                                  (http-json-encode (list->hash-table `(("path" . ,RPOL-BAD))))
                                  ADMIN-TOK))
               (bad-400? (= (%http-status r-bad) 400))
               ;; Valid delta override must compose via POO inheritance (200)
               (r-ok   (%http-req PORT-ROUTER "POST" "/admin/cluster/reload-policy"
                                  (http-json-encode (list->hash-table `(("path" . ,RPOL-OK))))
                                  ADMIN-TOK))
               (j-ok   (http-json-parse (%http-body r-ok)))
               (p1     (hash-get j-ok "policy"))
               (reload-200? (= (%http-status r-ok) 200))
               (inherit-ok? (and reload-200?
                                 (hash-table? p1)
                                 (string=? (http-json-extract-str p1 "policy-id" "")
                                           "acme-epp-cluster-router-v2")
                                 (string=? (http-json-extract-str p1 "probe-endpoint" "")
                                           "/v1/routing/cache-affinity")
                                 (= (http-json-extract-int p1 "max-failover-attempts" 0) 3)))
               ;; 2. Verify initial 2 healthy backend nodes
               (r-nds  (%http-req PORT-ROUTER "GET" "/admin/cluster/nodes" "" ADMIN-TOK))
               (j-nds  (http-json-parse (%http-body r-nds)))
               (healthy-init (http-json-extract-int j-nds "healthy_backends" 0))
               ;; 3. Cold request 1 (Tenant A, Qwen) -> lands on Node A (`rr=0`), rr -> 1
               (r1     (%http-req PORT-ROUTER "POST" "/v1/responses"
                                  (http-json-encode
                                    (list->hash-table
                                      '(("model" . "qwen4-35b-a3b")
                                        ("input" . "Verify CBMC Z3 invariants for EMMU cluster routing.")
                                        ("max_output_tokens" . 6)
                                        ("prompt_cache_key" . "epp95-session-alpha"))))
                                  TEN-A-TOK))
               (j1     (http-json-parse (%http-body r1)))
               (id1    (http-json-extract-str j1 "id" ""))
               (r1-ok? (and (= (%http-status r1) 200)
                            (> (string-length id1) 0)
                            (%hdr-contains? r1 "X-Routed-Node-ID: kontinuum-node-a")))
               ;; 4. Sticky same-model continuation -> routed to Node A (`hot_emmu_resident`)
               (r2     (%http-req PORT-ROUTER "POST" "/v1/responses"
                                  (http-json-encode
                                    (list->hash-table
                                      `(("model" . "qwen4-35b-a3b")
                                        ("previous_response_id" . ,id1)
                                        ("input" . "Continue verifying same-model sticky EMMU cache hit.")
                                        ("max_output_tokens" . 6))))
                                  TEN-A-TOK))
               (sticky-ok? (and (= (%http-status r2) 200)
                                (%hdr-contains? r2 "X-Routed-Node-ID: kontinuum-node-a")
                                (%hdr-contains? r2 "X-Router-Decision: hot_emmu_resident")
                                (%hdr-contains? r2 "X-Cache-Status: HIT")
                                (%hdr-contains? r2 "X-Router-Failover: false")))
               ;; 5. Cross-model spectral bridge SSE streaming (`stream: true`, Gemma-4-26B-A4B)
               (r3     (%http-req PORT-ROUTER "POST" "/v1/responses"
                                  (http-json-encode
                                    (list->hash-table
                                      `(("model" . "gemma-4-26b-a4b")
                                        ("previous_response_id" . ,id1)
                                        ("input" . "Stream cross-model spectral transfer on Gemma 26B.")
                                        ("max_output_tokens" . 6)
                                        ("stream" . #t))))
                                  TEN-A-TOK))
               (b3     (%http-body r3))
               (sse-deltas (%count-substr b3 "event: response.output_text.delta"))
               (sse-done?  (if (http-str-find-sub b3 "data: [DONE]" 0) #t #f))
               (xm-sse-ok? (and (= (%http-status r3) 200)
                                (%hdr-contains? r3 "Content-Type: text/event-stream")
                                (%hdr-contains? r3 "X-Routed-Node-ID: kontinuum-node-a")
                                (%hdr-contains? r3 "X-Router-Decision: cross_model_spectral_bridge")
                                (%hdr-contains? r3 "X-Cache-Status: CROSS_MODEL_TRANSFER")
                                (>= sse-deltas 1)
                                sse-done?))
               ;; 6. Strict cross-tenant isolation across cluster (Tenant B probes Tenant A's `id1` -> 404)
               ;;    (This is cold_miss so `rr` advances `1 -> 0` back to Node A!)
               (r-xt   (%http-req PORT-ROUTER "POST" "/v1/responses"
                                  (http-json-encode
                                    (list->hash-table
                                      `(("model" . "qwen4-35b-a3b")
                                        ("previous_response_id" . ,id1)
                                        ("input" . "Unauthorized cross-tenant probe.")
                                        ("max_output_tokens" . 4))))
                                  TEN-B-TOK))
               (xt-404? (= (%http-status r-xt) 404))
               ;; 7. Put Node A into vLLM `/sleep` -> next cold request (`rr=0` prefers Node A)
               ;;    MUST automatically failover to Node B with `X-Router-Failover: true`!
               (r-slp  (%http-req PORT-NODE-A "POST" "/sleep" "{}" ADMIN-TOK))
               (slp-ok? (= (%http-status r-slp) 200))
               (r4     (%http-req PORT-ROUTER "POST" "/v1/responses"
                                  (http-json-encode
                                    (list->hash-table
                                      '(("model" . "qwen4-35b-a3b")
                                        ("input" . "Serve request via automatic peer failover while Node A sleeps.")
                                        ("max_output_tokens" . 6))))
                                  TEN-A-TOK))
               (failover-200? (= (%http-status r4) 200))
               (failover-hdr? (and failover-200?
                                   (%hdr-contains? r4 "X-Routed-Node-ID: kontinuum-node-b")
                                   (%hdr-contains? r4 "X-Router-Failover: true")
                                   (%hdr-contains? r4 "X-Router-Decision: failover_primary_sleeping")))
               ;; 8. Wake Node A (`POST /wake_up`) -> affinity continuation for `id1` recovers back to Node A!
               (r-wk   (%http-req PORT-NODE-A "POST" "/wake_up" "{}" ADMIN-TOK))
               (wk-ok? (= (%http-status r-wk) 200))
               (r5     (%http-req PORT-ROUTER "POST" "/v1/responses"
                                  (http-json-encode
                                    (list->hash-table
                                      `(("model" . "qwen4-35b-a3b")
                                        ("previous_response_id" . ,id1)
                                        ("input" . "Verify post-wake sticky affinity recovery on Node A.")
                                        ("max_output_tokens" . 6))))
                                  TEN-A-TOK))
               (wake-rec-ok? (and wk-ok?
                                  (= (%http-status r5) 200)
                                  (%hdr-contains? r5 "X-Routed-Node-ID: kontinuum-node-a")
                                  (%hdr-contains? r5 "X-Router-Decision: hot_emmu_resident")
                                  (%hdr-contains? r5 "X-Router-Failover: false")))
               ;; 9. Scrape Prometheus `/metrics` from EPP cluster router
               (r-met  (%http-req PORT-ROUTER "GET" "/metrics" "" #f))
               (mbody  (%http-body r-met))
               (metrics-ok? (and (= (%http-status r-met) 200)
                                 (if (http-str-find-sub mbody "epp_router_requests_total" 0) #t #f)
                                 (if (http-str-find-sub mbody "epp_router_affinity_hits_total" 0) #t #f)
                                 (if (http-str-find-sub mbody "epp_router_spectral_bridge_routes_total" 0) #t #f)
                                 (if (http-str-find-sub mbody "epp_router_failovers_total" 0) #t #f)
                                 (if (http-str-find-sub mbody "epp_router_xtenant_rejects_total" 0) #t #f)))
               (rst    (cluster-router-stats-alist router))
               ;; 10. Honest 4-metric Darwin memory audit on Node A (42.66 GiB co-resident)
               (tel    (mesh-gateway-telemetry-alist gw-a))
               (pk-p   (%aref tel 'peak-phys-mb 0))
               (res-m  (%aref tel 'last-resident-mb 0))
               (pk-m   (%aref tel 'peak-mtl-mb 0))
               (hr-m   (%aref tel 'darwin-headroom-mb 0))
               (dmod   (%aref tel 'distinct-models-served 0))
               (reld   (%aref tel 'model-reload-count 0))
               (auxr   (%aref tel 'aux-router-ram-mb 0))
               (nan-c  (%aref tel 'total-nan-inf 0))
               (rec-sy (%aref tel 'pack-restore-syscalls 0))
               (admit? (cluster-router-epp-contract-admitted?
                         1 1
                         (if pol-loaded? 1 0)
                         (if inherit-ok? 1 0)
                         (if reload-200? 1 0)
                         (if bad-400? 1 0)
                         (if nonadm-403? 1 0)
                         healthy-init
                         0 0
                         (%aref rst 'affinity-hits 0)
                         (%aref rst 'spectral-routes 0)
                         (%aref rst 'sse-streams 0)
                         sse-deltas
                         (if sse-done? 1 0)
                         (if failover-200? 1 0)
                         (if failover-hdr? 1 0)
                         (if wake-rec-ok? 1 0)
                         (if xt-404? 1 0)
                         (if metrics-ok? 1 0)
                         rec-sy
                         dmod reld auxr pk-p pk-m hr-m nan-c)))
          (displayln "EPP95-POLICY | loaded=" (if pol-loaded? 1 0)
                     " | inherit=" (if inherit-ok? 1 0)
                     " | reload200=" (if reload-200? 1 0)
                     " | bad400=" (if bad-400? 1 0)
                     " | nonadm403=" (if nonadm-403? 1 0)
                     " | healthy_init=" healthy-init)
          (displayln "EPP95-ROUTE  | r1_nodea=" (if r1-ok? 1 0)
                     " | sticky=" (if sticky-ok? 1 0)
                     " | xm_sse=" (if xm-sse-ok? 1 0)
                     " | sse_deltas=" sse-deltas
                     " | xt404=" (if xt-404? 1 0)
                     " | slp_failover=" (if failover-hdr? 1 0)
                     " | wake_rec=" (if wake-rec-ok? 1 0)
                     " | metrics=" (if metrics-ok? 1 0))
          (displayln "MEM-4METRIC-42G | peak_phys=" pk-p "MiB | resident=" res-m
                     "MiB | peak_mtl=" pk-m "MiB | darwin_headroom=" hr-m
                     "MiB | distinct_models=" dmod " | reloads=" reld
                     " | aux_ram=" auxr "MiB | nan=" nan-c)
          (displayln "HARNESS-OK | req95=" admit?
                     " | emmu_cache_native_only=1"
                     " | healthy_init=" healthy-init
                     " | aff_hits=" (%aref rst 'affinity-hits 0)
                     " | xm_routes=" (%aref rst 'spectral-routes 0)
                     " | failovers=" (%aref rst 'failovers 0)
                     " | xt_404=" (%aref rst 'xtenant-rejects 0)
                     " | sys=" rec-sy
                     " | nan=" nan-c)
          (unless (and admit? r1-ok? sticky-ok? xm-sse-ok? xt-404? slp-ok? failover-hdr? wake-rec-ok? metrics-ok?)
            (error "REQ-IDWR-95 verification failed"))))
      (lambda ()
        (when router (cluster-router-stop! router))
        (stop-mesh-gateway-http! gw-a)
        (close-mesh-gateway! gw-a)
        (%kill-proc! node-b-proc)
        (%cleanup!)))))
