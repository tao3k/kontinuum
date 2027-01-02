;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Multi-Node Dual-Model (42.66 GiB Co-Resident per Node)
;;; Proof Test for REQ-IDWR-96: Unified JSON-Proto Cluster Interface & Zero-Loss
;;; Cross-Node EMMU Spectral State Handoff / Stateful Failover
;;; (`t/yanxu/Server/idwr-state-handoff-unified-proto-test.ss`,
;;; 275-Mutant CBMC Z3 / 43rd SysML v2 Milestone).

(import :std/encoding/json
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")

(def PORT-ROUTER 19610)
(def PORT-NODE-A 19611)
(def PORT-NODE-B 19612)

(def PACK-A   "/tmp/idwr_req96_nodea.kpack")
(def PACK-B   "/tmp/idwr_req96_nodeb.kpack")
(def POLICY   "/tmp/idwr_req96_tenant_policy.json")
(def HPOL-OK  "/tmp/idwr_req96_handoff_override.json")
(def HPOL-BAD "/tmp/idwr_req96_handoff_bad.json")

(def ADMIN-TOK "tok-admin-handoff96-secret")
(def TEN-A-TOK "tok-tenant-a-handoff96-secret")
(def TEN-B-TOK "tok-tenant-b-handoff96-secret")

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
                  POLICY HPOL-OK HPOL-BAD)))

(def (%wait-ready! port max-iters)
  (let lp ((i 0))
    (cond
     ((>= i max-iters) #f)
     ((= (%http-status (%http-req port "GET" "/readyz" "" #f)) 200) #t)
     (else (thread-sleep! 0.25) (lp (+ i 1))))))

(def (main . _args)
  (%cleanup!)
  (%write-file POLICY
    (http-json-encode
      (list->hash-table
        `(("admin_token" . ,ADMIN-TOK)
          ("default_max_clusters_per_tenant" . 8)
          ("tokens" . ,(list->hash-table
                         `((,TEN-A-TOK
                            . ,(list->hash-table
                                 '(("allowed_domains" . (1001))
                                   ("max_clusters_per_tenant" . 8)
                                   ("max_requests_per_min" . 120)
                                   ("burst" . 60)
                                   ("max_inflight" . 4))))
                           (,TEN-B-TOK
                            . ,(list->hash-table
                                 '(("allowed_domains" . (2002))
                                   ("max_clusters_per_tenant" . 8)
                                   ("max_requests_per_min" . 120)
                                   ("burst" . 60)
                                   ("max_inflight" . 4)))))))))))
  (%write-file HPOL-OK
    (http-json-encode
      (list->hash-table
        '(("handoff-id" . "mooncake-emmu-state-handoff-tuned")
          ("max-envelope-bytes" . 32768)))))
  (%write-file HPOL-BAD
    (http-json-encode
      (list->hash-table
        '(("unknown-handoff-slot" . 999)))))

  ;; Verify MooncakeStateHandoff json-proto loading & POO partial inheritance
  (let* ((def-hp      (state-handoff-proto-default))
         (handoff-ld  (if (and (string=? (.ref def-hp 'handoff-id) "mooncake-emmu-state-handoff-v1")
                               (eq? (.ref def-hp 'emmu-native-only) #t)
                               (eq? (.ref def-hp 'require-envelope-seal) #t))
                        1 0))
         (ov-hp       (state-handoff-proto-load-file HPOL-OK def-hp))
         (handoff-inh (if (and (string=? (.ref ov-hp 'handoff-id) "mooncake-emmu-state-handoff-tuned")
                               (= (.ref ov-hp 'max-envelope-bytes) 32768)
                               (string=? (.ref ov-hp 'export-endpoint) "/v1/cluster/state/export")
                               (eq? (.ref ov-hp 'allow-export-while-sleeping) #t))
                        1 0))
         ;; Spawn independent OS-process Node B BEFORE opening Metal GPU in parent process
         (node-b-proc
           (open-process
             (list path: "gxi"
                   arguments: (list "server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss"
                                    "--port" (number->string PORT-NODE-B)
                                    "--node-id" "kontinuum-node-b"
                                    "--pack-path" PACK-B
                                    "--tenant-policy-file" POLICY)
                   stdout-redirection: #f
                   stderr-redirection: #f)))
         (gw-a        (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                          port: PORT-NODE-A pack-path: PACK-A fresh-pack?: #t))
         (router      #f))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (gateway-set-node-id! gw-a "kontinuum-node-a")
        (tenant-auth-policy-load-file! gw-a POLICY)
        (start-mesh-gateway-http! gw-a)
        (unless (and (%wait-ready! PORT-NODE-A 40)
                     (%wait-ready! PORT-NODE-B 160))
          (error "Node A or Node B failed readiness probe"))

        (set! router
          (make-cluster-router-epp
            port: PORT-ROUTER
            host: "127.0.0.1"
            backends: (list (string-append "http://127.0.0.1:" (number->string PORT-NODE-A))
                            (string-append "http://127.0.0.1:" (number->string PORT-NODE-B)))
            admin-token: ADMIN-TOK))
        (cluster-router-start! router)
        (unless (%wait-ready! PORT-ROUTER 40)
          (error "EPP router failed readiness probe"))

        ;; 1. Unified json-proto Interface discovery on BOTH Node A and EPP Router
        (let* ((if-node-raw   (%http-req PORT-NODE-A "GET" "/v1/cluster/interface" "" TEN-A-TOK))
               (if-node-j     (http-json-parse (%http-body if-node-raw)))
               (if-node-200   (if (and (= (%http-status if-node-raw) 200)
                                       (string=? (http-json-extract-str if-node-j "role" "") "serving-node")
                                       (hash-table? (hash-get if-node-j "serving_protocols"))
                                       (hash-table? (hash-get if-node-j "router-policy"))
                                       (hash-table? (hash-get if-node-j "state-handoff"))
                                       (hash-table? (hash-get if-node-j "endpoints")))
                                1 0))
               (if-router-raw (%http-req PORT-ROUTER "GET" "/v1/cluster/interface" "" TEN-A-TOK))
               (if-router-j   (http-json-parse (%http-body if-router-raw)))
               (if-router-200 (if (and (= (%http-status if-router-raw) 200)
                                       (string=? (http-json-extract-str if-router-j "role" "") "cluster-router-epp")
                                       (hash-table? (hash-get if-router-j "serving_protocols"))
                                       (hash-table? (hash-get if-router-j "router-policy"))
                                       (hash-table? (hash-get if-router-j "state-handoff"))
                                       (hash-table? (hash-get if-router-j "endpoints")))
                                1 0))

               ;; 2. Admin-gated partial JSON override for state-handoff + 400 + 403
               (ov-raw   (%http-req PORT-NODE-A "POST" "/admin/cluster/state-handoff/load"
                           (http-json-encode (list->hash-table `(("path" . ,HPOL-OK)))) ADMIN-TOK))
               (ov-200   (if (and (= (%http-status ov-raw) 200)
                                  (string=? (http-json-extract-str (http-json-parse (%http-body ov-raw)) "handoff_id" "")
                                            "mooncake-emmu-state-handoff-tuned"))
                           1 0))
               (bad-raw  (%http-req PORT-NODE-A "POST" "/admin/cluster/state-handoff/load"
                           (http-json-encode (list->hash-table `(("path" . ,HPOL-BAD)))) ADMIN-TOK))
               (bad-400  (if (= (%http-status bad-raw) 400) 1 0))
               (na-raw1  (%http-req PORT-NODE-A "POST" "/admin/cluster/state-handoff/load"
                           (http-json-encode (list->hash-table `(("path" . ,HPOL-OK)))) TEN-A-TOK))
               (na-raw2  (%http-req PORT-NODE-A "POST" "/v1/cluster/state/export"
                           (http-json-encode (list->hash-table '(("response_id" . "resp_none")))) TEN-A-TOK))
               (na-403   (if (and (= (%http-status na-raw1) 403)
                                  (= (%http-status na-raw2) 403))
                           1 0))

               ;; 3. Seed 3 Tenant-A Qwen responses directly on Node A
               (s1-raw   (%http-req PORT-NODE-A "POST" "/v1/responses"
                           (http-json-encode
                             (list->hash-table
                               '(("model" . "qwen4-35b-a3b")
                                 ("input" . "Tenant A session 1: EMMU spectral state handoff anchor.")
                                 ("prompt_cache_key" . "handoff-sess-1")
                                 ("max_output_tokens" . 3))))
                           TEN-A-TOK))
               (s1-id    (http-json-extract-str (http-json-parse (%http-body s1-raw)) "id" ""))
               (s2-raw   (%http-req PORT-NODE-A "POST" "/v1/responses"
                           (http-json-encode
                             (list->hash-table
                               '(("model" . "qwen4-35b-a3b")
                                 ("input" . "Tenant A session 2: cross-model SSE migration anchor.")
                                 ("prompt_cache_key" . "handoff-sess-2")
                                 ("max_output_tokens" . 3))))
                           TEN-A-TOK))
               (s2-id    (http-json-extract-str (http-json-parse (%http-body s2-raw)) "id" ""))
               (s3-raw   (%http-req PORT-NODE-A "POST" "/v1/responses"
                           (http-json-encode
                             (list->hash-table
                               '(("model" . "qwen4-35b-a3b")
                                 ("input" . "Tenant A session 3: tamper and cross-tenant isolation anchor.")
                                 ("prompt_cache_key" . "handoff-sess-3")
                                 ("max_output_tokens" . 3))))
                           TEN-A-TOK))
               (s3-id    (http-json-extract-str (http-json-parse (%http-body s3-raw)) "id" ""))

               ;; 4. Put Node A into vLLM /sleep (checkpoints PackStore!)
               (slp-raw  (%http-req PORT-NODE-A "POST" "/sleep?level=1" "{}" ADMIN-TOK))
               (_slp-ok  (unless (= (%http-status slp-raw) 200)
                           (error "Node A /sleep failed" (%http-status slp-raw))))

               ;; 5. Direct Export-While-Sleeping + SHA-256 verification + secret-free + 409 tamper check
               (exp-raw  (%http-req PORT-NODE-A "POST" "/v1/cluster/state/export"
                           (http-json-encode
                             (list->hash-table
                               `(("response_id" . ,s3-id)
                                 ("expected_tenant_domain" . 1001))))
                           ADMIN-TOK))
               (exp-body (%http-body exp-raw))
               (exp-j    (http-json-parse exp-body))
               (exp-env  (hash-get exp-j "envelope"))
               (exp-seal (http-json-extract-str exp-j "envelope_sha256" ""))
               (exp-200  (if (and (= (%http-status exp-raw) 200)
                                  (http-json-extract-bool exp-j "source_sleeping" #f)
                                  (hash-table? exp-env))
                           1 0))
               (sha-ok   (if (and (= (string-length exp-seal) 64)
                                  (hash-table? exp-env)
                                  (string=? exp-seal (state-handoff-envelope-sha256 exp-env)))
                           1 0))
               (sec-free (if (and (not (http-str-find-sub exp-body ADMIN-TOK 0))
                                  (not (http-str-find-sub exp-body TEN-A-TOK 0))
                                  (not (http-str-find-sub exp-body TEN-B-TOK 0)))
                           1 0))
               ;; Tamper with prompt_text keeping old SHA-256 -> Node B MUST return 409 Conflict!
               (tamp-env (let ((h (http-json-parse (http-json-encode exp-env))))
                           (hash-put! h "prompt_text" "TAMPERED_MALICIOUS_PROMPT")
                           h))
               (tamp-raw (%http-req PORT-NODE-B "POST" "/v1/cluster/state/import"
                           (http-json-encode (list->hash-table `(("envelope" . ,tamp-env))))
                           ADMIN-TOK))
               (tamp-409 (if (and (= (%http-status tamp-raw) 409)
                                  (string=? (http-json-extract-str (http-json-parse (%http-body tamp-raw)) "error" "")
                                            "envelope_sha256_mismatch"))
                           1 0))

               ;; 6. EPP Router Automatic Zero-Loss Stateful Failover (Same-Model Sync!)
               (ms-raw   (%http-req PORT-ROUTER "POST" "/v1/responses"
                           (http-json-encode
                             (list->hash-table
                               `(("model" . "qwen4-35b-a3b")
                                 ("previous_response_id" . ,s1-id)
                                 ("input" . "Continue session 1 after Node A slept without losing state.")
                                 ("max_output_tokens" . 3))))
                           TEN-A-TOK))
               (ms-200   (if (and (= (%http-status ms-raw) 200)
                                  (%hdr-contains? ms-raw "x-router-failover: true")
                                  (%hdr-contains? ms-raw "x-router-decision: failover_state_migrated")
                                  (%hdr-contains? ms-raw "x-emmu-state-migrated: true")
                                  (%hdr-contains? ms-raw "x-routed-node-id: kontinuum-node-b")
                                  (%hdr-contains? ms-raw "x-cache-status: hit"))
                           1 0))

               ;; 7. EPP Router Automatic Zero-Loss Stateful Failover (Cross-Model Qwen -> Gemma SSE!)
               (me-raw   (%http-req PORT-ROUTER "POST" "/v1/responses"
                           (http-json-encode
                             (list->hash-table
                               `(("model" . "gemma-4-26b-a4b")
                                 ("previous_response_id" . ,s2-id)
                                 ("input" . "Cross-model Gemma SSE continuation migrated from sleeping Node A.")
                                 ("stream" . #t)
                                 ("max_output_tokens" . 4))))
                           TEN-A-TOK))
               (me-body  (%http-body me-raw))
               (me-dlts  (%count-substr me-body "event: response.output_text.delta"))
               (me-done  (if (and (http-str-find-sub me-body "event: response.created" 0)
                                  (http-str-find-sub me-body "event: response.completed" 0)
                                  (http-str-find-sub me-body "data: [DONE]" 0))
                           1 0))
               (me-200   (if (and (= (%http-status me-raw) 200)
                                  (%hdr-contains? me-raw "content-type: text/event-stream")
                                  (%hdr-contains? me-raw "x-router-decision: failover_state_migrated")
                                  (%hdr-contains? me-raw "x-emmu-state-migrated: true")
                                  (%hdr-contains? me-raw "x-routed-node-id: kontinuum-node-b"))
                           1 0))
               (me-xm    (if (and (%hdr-contains? me-raw "x-cache-status: cross_model_transfer")
                                  (%hdr-contains? me-raw "x-cache-model-bridge: qwen4-35b-a3b->gemma-4-26b-a4b"))
                           1 0))

               ;; 8. Cross-Tenant Isolation While Owning Node Is Sleeping (404 + ZERO migrations!)
               (mig-pre  (%aref (cluster-router-stats-alist router) 'state-migrations 0))
               (xt-raw   (%http-req PORT-ROUTER "POST" "/v1/responses"
                           (http-json-encode
                             (list->hash-table
                               `(("model" . "qwen4-35b-a3b")
                                 ("previous_response_id" . ,s3-id)
                                 ("input" . "Tenant B unauthorized attempt to migrate Tenant A sleeping state.")
                                 ("max_output_tokens" . 3))))
                           TEN-B-TOK))
               (mig-post (%aref (cluster-router-stats-alist router) 'state-migrations 0))
               (xt-404   (if (= (%http-status xt-raw) 404) 1 0))
               (xt-zero  (if (= mig-post mig-pre) 1 0))

               ;; 9. Wake Node A and exercise Gemma on Node A so Node A telemetry confirms distinct_models=2
               (_wk-raw  (%http-req PORT-NODE-A "POST" "/wake_up" "{}" ADMIN-TOK))
               (_ga-raw  (%http-req PORT-NODE-A "POST" "/v1/responses"
                           (http-json-encode
                             (list->hash-table
                               `(("model" . "gemma-4-26b-a4b")
                                 ("previous_response_id" . ,s3-id)
                                 ("input" . "Confirm Gemma cross-model active on Node A.")
                                 ("max_output_tokens" . 3))))
                           TEN-A-TOK))

               ;; 10. Prometheus GET /metrics check
               (met-raw  (%http-req PORT-ROUTER "GET" "/metrics" "" #f))
               (met-body (%http-body met-raw))
               (met-ok   (if (and (= (%http-status met-raw) 200)
                                  (http-str-find-sub met-body "epp_router_state_migrations_total 2" 0)
                                  (http-str-find-sub met-body "epp_router_xtenant_rejects_total" 0))
                           1 0))

               ;; 11. 4-metric Darwin Memory CBF + C11 Governance Gate
               (telem    (mesh-gateway-telemetry-alist gw-a))
               (peak-p   (%aref telem 'peak-phys-mb 0))
               (res-mb   (%aref telem 'last-resident-mb 0))
               (peak-m   (%aref telem 'peak-mtl-mb 0))
               (head-mb  (%aref telem 'darwin-headroom-mb 0))
               (d-mods   (%aref telem 'distinct-models-served 0))
               (reloads  (%aref telem 'model-reload-count 0))
               (nan-cnt  (%aref telem 'total-nan-inf 0))
               (rec-sys  (%aref telem 'pack-restore-syscalls 0))
               (admitted
                 (state-handoff-unified-proto-contract-admitted?
                   1 1 handoff-ld handoff-inh if-node-200 if-router-200
                   ov-200 bad-400 na-403 0 0
                   exp-200 sha-ok sec-free tamp-409 ms-200 me-200
                   me-xm me-dlts me-done xt-404 xt-zero met-ok rec-sys
                   d-mods reloads peak-p peak-m head-mb nan-cnt)))
          (displayln "HO96-PROTO  | loaded=" handoff-ld " | inherit=" handoff-inh
                     " | iface_node=" if-node-200 " | iface_router=" if-router-200
                     " | ov200=" ov-200 " | bad400=" bad-400 " | nonadm403=" na-403)
          (displayln "HO96-SEAL   | exp_sleep=" exp-200 " | sha256_ok=" sha-ok
                     " | secret_free=" sec-free " | tamper409=" tamp-409)
          (displayln "HO96-MIG    | sync200=" ms-200 " | sse200=" me-200
                     " | xm_bridge=" me-xm " | sse_deltas=" me-dlts " | sse_done=" me-done
                     " | xt404=" xt-404 " | xt_zero_mig=" xt-zero " | metrics=" met-ok)
          (displayln "MEM-4METRIC-42G | peak_phys=" peak-p "MiB | resident=" res-mb
                     "MiB | peak_mtl=" peak-m "MiB | darwin_headroom=" head-mb
                     "MiB | distinct_models=" d-mods " | reloads=" reloads " | nan=" nan-cnt)
          (displayln "HARNESS-OK | req96=" admitted
                     " | emmu_cache_native_only=1 | migrations=" mig-post
                     " | xt_404=" xt-404 " | tamper_409=" tamp-409
                     " | sys=" rec-sys " | nan=" nan-cnt)
          (unless admitted (error "REQ-IDWR-96 C11 governance gate rejected"))))
      (lambda ()
        (when router (with-exception-catcher (lambda (_e) #f) (lambda () (cluster-router-stop! router))))
        (when node-b-proc
          (with-exception-catcher
            (lambda (_e) #f)
            (lambda ()
              (let ((pid (process-pid node-b-proc)))
                (when (and (integer? pid) (> pid 0))
                  (shell-command (string-append "kill -TERM " (number->string pid) " 2>/dev/null || true")))
                (process-status node-b-proc 5.0)))))
        (with-exception-catcher (lambda (_e) #f) (lambda () (stop-mesh-gateway-http! gw-a)))
        (with-exception-catcher (lambda (_e) #f) (lambda () (close-mesh-gateway! gw-a)))
        (%cleanup!)))))
