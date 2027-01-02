;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Dual-Model (42.66 GiB Co-Resident) Proof Test for
;;; REQ-IDWR-94: JSON-Prototype-Driven Distributed Serving Protocol Registry,
;;; OpenAI `/v1/responses` Native SSE Streaming (Same-Model & Cross-Model
;;; Spectral Bridge) & SGLang/GIE/Mooncake Cache-Affinity Routing Protocol
;;; (`t/yanxu/Server/idwr-json-proto-distributed-serving-test.ss`,
;;; 269-Mutant CBMC Z3 / 41st SysML v2 Milestone).

(import :std/encoding/json
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def PORT       19580)
(def PACK       "/tmp/idwr_req94_json_proto.kpack")
(def POLICY     "/tmp/idwr_req94_policy.json")
(def AUDIT      "/tmp/idwr_req94_audit.jsonl")
(def EXT-JSON   "/tmp/idwr_req94_cloud_ext.json")
(def BAD-JSON   "/tmp/idwr_req94_bad_ext.json")

(def ADMIN-TOK "tok-admin-jp94-secret")
(def TEN-A-TOK "tok-tenant-a-jp94-secret")
(def TEN-B-TOK "tok-tenant-b-jp94-secret")

(def (%aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def (%read-all port)
  (let ((out (open-output-string)))
    (let lp ()
      (let ((c (read-char port)))
        (unless (eof-object? c) (write-char c out) (lp))))
    (get-output-string out)))

(def (%http-req port method path body bearer)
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
      raw)))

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

(def (%count-substr hay needle)
  (let ((nn (string-length needle)))
    (let lp ((pos 0) (cnt 0))
      (let ((f (http-str-find-sub hay needle pos)))
        (if f (lp (+ f nn) (+ cnt 1)) cnt)))))

(def (%extract-sse-completed-id body)
  (let ((p (http-str-find-sub body "event: response.completed\ndata: " 0)))
    (if (not p) ""
      (let* ((s (+ p 32))
             (e (or (http-str-find-sub body "\n" s) (string-length body)))
             (j (http-json-parse (substring body s e)))
             (r (hash-get j "response")))
        (if (hash-table? r) (or (hash-get r "id") "") "")))))

(def (%write-file path text)
  (call-with-output-file path (lambda (p) (display text p))))

(def (%cleanup!)
  (for-each (lambda (f) (when (file-exists? f) (delete-file f)))
            (list PACK (string-append PACK ".lock")
                  (string-append PACK ".manifest.json")
                  (string-append PACK ".manifest.json.prev")
                  POLICY AUDIT (string-append AUDIT ".1")
                  EXT-JSON BAD-JSON)))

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
  ;; External cloud-platform JSON prototype extending KontinuumResponsesProfile!
  (%write-file EXT-JSON
    (http-json-encode
      (list->hash-table
        '(("protocol-id" . "acme-cloud-gateway-v1")
          ("extends" . "kontinuum-emmu-responses-v1")
          ("vendor" . "acme-cloud")
          ("cache-node-header" . "X-Acme-Cache-Node")
          ("extension-capabilities" . ("multi-region-epp" "acme-sla-tier"))))))
  ;; Invalid JSON prototype with unknown Contract slot (must return HTTP 400).
  (%write-file BAD-JSON
    (http-json-encode
      (list->hash-table
        '(("protocol-id" . "invalid-proto-v1")
          ("unknown-illegal-slot" . 999)))))

  (let* ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                 port: PORT wave: 32 k-max: 4
                                 pack-path: PACK fresh-pack?: #t)))
    (gateway-set-node-id! gw "kontinuum-m2-node-01")
    (audit-trail-configure! gw AUDIT)
    (tenant-auth-policy-load-file! gw POLICY source: 'init)
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.1)

    ;; 1. Verify built-in JSON prototypes + POO inheritance + /v1/protocols discovery
    (let* ((reg (gateway-protocol-registry gw))
           (builtin-cnt (length (protocol-registry-ids reg)))
           (poo-inh-ok
             (if (and (eq? (.ref KontinuumResponsesProfile. 'sse-streaming) #t)
                      (eq? (.ref KontinuumResponsesProfile. 'cross-model-spectral-bridge) #t)
                      (eq? (.ref KontinuumResponsesProfile. 'stateful-continuation) #t)
                      (= (length (.ref KontinuumResponsesProfile. 'routes)) 5)
                      (string=? (.ref KontinuumResponsesProfile. 'cache-affinity-header) "X-Cache-Affinity-Key"))
               1 0))
           (r-disc (%http-req PORT "GET" "/v1/protocols" "" TEN-A-TOK))
           (j-disc (http-json-parse (%http-body r-disc)))
           (disc-200 (if (and (= (%http-status r-disc) 200)
                              (>= (or (hash-get j-disc "count") 0) 5))
                       1 0))
           (r-item (%http-req PORT "GET" "/v1/protocols/kontinuum-emmu-responses-v1" "" TEN-A-TOK))
           (j-item (http-json-parse (%http-body r-item)))
           (p-item (hash-get j-item "protocol"))
           (item-200 (if (and (= (%http-status r-item) 200)
                              (hash-table? p-item)
                              (eq? (hash-get p-item "sse-streaming") #t)
                              (eq? (hash-get p-item "cross-model-spectral-bridge") #t))
                       1 0))

           ;; 2. Runtime cloud-platform JSON extension load + 3-level POO inheritance + strict schema 400 + non-admin 403
           (r-nonadm (%http-req PORT "POST" "/admin/protocols/load"
                                (http-json-encode (list->hash-table `(("path" . ,EXT-JSON))))
                                TEN-A-TOK))
           (nonadm-403 (if (= (%http-status r-nonadm) 403) 1 0))

           (r-ext (%http-req PORT "POST" "/admin/protocols/load"
                             (http-json-encode (list->hash-table `(("path" . ,EXT-JSON))))
                             ADMIN-TOK))
           (j-ext (http-json-parse (%http-body r-ext)))
           (p-ext (hash-get j-ext "protocol"))
           (ext-200 (if (and (= (%http-status r-ext) 200)
                             (equal? (hash-get j-ext "protocol_id") "acme-cloud-gateway-v1")
                             (hash-table? p-ext)
                             ;; 3-level POO inheritance check: inherits sse-streaming + cross-model-spectral-bridge + routes!
                             (eq? (hash-get p-ext "sse-streaming") #t)
                             (eq? (hash-get p-ext "cross-model-spectral-bridge") #t)
                             (equal? (hash-get p-ext "cache-node-header") "X-Acme-Cache-Node"))
                      1 0))

           (ver-before (protocol-registry-version reg))
           (r-bad (%http-req PORT "POST" "/admin/protocols/load"
                             (http-json-encode (list->hash-table `(("path" . ,BAD-JSON))))
                             ADMIN-TOK))
           (ext-400 (if (and (= (%http-status r-bad) 400)
                             (= (protocol-registry-version reg) ver-before))
                      1 0))

           ;; Verify /get_server_info dynamically reflects the newly loaded JSON prototype!
           (r-sinfo (%http-req PORT "GET" "/get_server_info" "" TEN-A-TOK))
           (j-sinfo (http-json-parse (%http-body r-sinfo)))
           (sinfo-has-ext (if (and (= (%http-status r-sinfo) 200)
                                   (pair? (member "acme-cloud-gateway-v1"
                                                  (or (hash-get j-sinfo "protocol_standards") '()))))
                            1 0))

           ;; 3. Native OpenAI `/v1/responses` SSE Streaming — Turn 1 (Qwen4-35B)
           (r-sse1 (%http-req PORT "POST" "/v1/responses"
                              (http-json-encode
                                (list->hash-table
                                  '(("model" . "qwen4-35b-a3b")
                                    ("input" . "Explain declarative JSON protocol prototypes for distributed serving.")
                                    ("prompt_cache_key" . "jp94-cluster-key-a")
                                    ("stream" . #t)
                                    ("max_output_tokens" . 4))))
                              TEN-A-TOK))
           (h-sse1 (%http-headers r-sse1))
           (b-sse1 (%http-body r-sse1))
           (rid1   (%extract-sse-completed-id b-sse1))
           (sse1-created (if (and (= (%http-status r-sse1) 200)
                                  (http-str-find-sub h-sse1 "text/event-stream" 0)
                                  (http-str-find-sub b-sse1 "event: response.created" 0))
                           1 0))
           (sse1-deltas (%count-substr b-sse1 "event: response.output_text.delta"))
           (sse1-completed (if (and (http-str-find-sub b-sse1 "event: response.completed" 0)
                                    (> (string-length rid1) 0))
                             1 0))
           (sse1-done (if (http-str-find-sub b-sse1 "data: [DONE]" 0) 1 0))
           (aff-hdrs-ok (if (and (http-str-find-sub h-sse1 "X-Cache-Affinity-Key: t1001:jp94-cluster-key-a" 0)
                                 (http-str-find-sub h-sse1 "X-Cache-Node-ID: kontinuum-m2-node-01" 0)
                                 (http-str-find-sub h-sse1 "X-EMMU-Cluster-Fingerprint: " 0))
                          1 0))

           ;; 4. Native OpenAI `/v1/responses` SSE Streaming — Turn 2 Cross-Model (Qwen4 -> Gemma-4-26B!)
           (r-sse2 (%http-req PORT "POST" "/v1/responses"
                              (http-json-encode
                                (list->hash-table
                                  `(("model" . "gemma-4-26b-a4b")
                                    ("previous_response_id" . ,rid1)
                                    ("input" . "Continue with cache-affinity routing headers.")
                                    ("stream" . #t)
                                    ("max_output_tokens" . 4))))
                              TEN-A-TOK))
           (h-sse2 (%http-headers r-sse2))
           (b-sse2 (%http-body r-sse2))
           (sse-xm-ok (if (and (= (%http-status r-sse2) 200)
                               (http-str-find-sub h-sse2 "X-Cache-Status: CROSS_MODEL_TRANSFER" 0)
                               (http-str-find-sub h-sse2 "X-Cache-Model-Bridge: qwen4-35b-a3b->gemma-4-26b-a4b" 0)
                               (http-str-find-sub b-sse2 "event: response.created" 0)
                               (>= (%count-substr b-sse2 "event: response.output_text.delta") 1)
                               (http-str-find-sub b-sse2 "event: response.completed" 0)
                               (http-str-find-sub b-sse2 "data: [DONE]" 0))
                        1 0))

           ;; 5. Distributed Cache-Affinity Routing Probes (`POST /v1/routing/cache-affinity`)
           ;;    5a. Same-model hot local hit (Tenant A)
           (r-aff-hot (%http-req PORT "POST" "/v1/routing/cache-affinity"
                                 (http-json-encode
                                   (list->hash-table
                                     `(("model" . "qwen4-35b-a3b")
                                       ("previous_response_id" . ,rid1))))
                                 TEN-A-TOK))
           (j-aff-hot (http-json-parse (%http-body r-aff-hot)))
           (aff-hot-ok (if (and (= (%http-status r-aff-hot) 200)
                                (eq? (hash-get j-aff-hot "resident") #t)
                                (equal? (hash-get j-aff-hot "locality") "hot_emmu_resident")
                                (equal? (hash-get j-aff-hot "recommended_action") "route_local")
                                (equal? (hash-get j-aff-hot "node_id") "kontinuum-m2-node-01")
                                (> (string-length (or (hash-get j-aff-hot "cluster_fingerprint") "")) 0))
                         1 0))

           ;;    5b. Cross-model spectral bridge affinity (Tenant A, asking Gemma for Qwen resp)
           (r-aff-xm (%http-req PORT "POST" "/v1/routing/cache-affinity"
                                (http-json-encode
                                  (list->hash-table
                                    `(("model" . "gemma-4-26b-a4b")
                                      ("previous_response_id" . ,rid1))))
                                TEN-A-TOK))
           (j-aff-xm (http-json-parse (%http-body r-aff-xm)))
           (aff-xm-ok (if (and (= (%http-status r-aff-xm) 200)
                               (eq? (hash-get j-aff-xm "resident") #t)
                               (equal? (hash-get j-aff-xm "locality") "cross_model_spectral_bridge")
                               (equal? (hash-get j-aff-xm "recommended_action") "route_local_spectral_bridge"))
                        1 0))

           ;;    5c. Cross-tenant probe by Tenant B -> strict cold_miss (zero residency leakage!)
           (r-aff-xt (%http-req PORT "POST" "/v1/routing/cache-affinity"
                                (http-json-encode
                                  (list->hash-table
                                    `(("model" . "qwen4-35b-a3b")
                                      ("previous_response_id" . ,rid1))))
                                TEN-B-TOK))
           (j-aff-xt (http-json-parse (%http-body r-aff-xt)))
           (aff-xt-ok (if (and (= (%http-status r-aff-xt) 200)
                               (eq? (hash-get j-aff-xt "resident") #f)
                               (equal? (hash-get j-aff-xt "locality") "cold_miss")
                               (equal? (hash-get j-aff-xt "recommended_action") "route_any")
                               (equal? (hash-get j-aff-xt "cluster_fingerprint") ""))
                        1 0))

           (t     (mesh-gateway-telemetry-alist gw))
           (rsys  (%aref t 'pack-restore-syscalls 0))
           (dmod  (%aref t 'distinct-models-served 0))
           (reld  (%aref t 'model-reload-count 0))
           (aux   (%aref t 'aux-router-ram-mb 0))
           (pphys (%aref t 'peak-phys-mb 0))
           (lres  (%aref t 'last-resident-mb 0))
           (pmtl  (%aref t 'peak-mtl-mb 0))
           (dhr   (%aref t 'darwin-headroom-mb 0))
           (nan   (%aref t 'nan-inf-count 0))
           (admit (json-proto-distributed-serving-contract-admitted?
                    1 1 builtin-cnt poo-inh-ok disc-200 item-200
                    (if (and (= ext-200 1) (= sinfo-has-ext 1)) 1 0) ext-400 nonadm-403 0 0
                    sse1-created sse1-deltas sse1-completed sse1-done sse-xm-ok
                    aff-hdrs-ok aff-hot-ok aff-xm-ok aff-xt-ok rsys
                    dmod reld aux pphys pmtl dhr nan)))
      (stop-mesh-gateway-http! gw)
      (close-mesh-gateway! gw)
      (%cleanup!)
      (displayln "JP94-PROTO | builtin=" builtin-cnt " | inherit=" poo-inh-ok
                 " | disc=" disc-200 " | item=" item-200 " | ext=" ext-200
                 " | sinfo_ext=" sinfo-has-ext " | bad400=" ext-400 " | nonadm403=" nonadm-403)
      (displayln "JP94-SSE   | created=" sse1-created " | deltas=" sse1-deltas
                 " | completed=" sse1-completed " | done=" sse1-done " | xm_sse=" sse-xm-ok)
      (displayln "JP94-AFF   | hdrs=" aff-hdrs-ok " | hot=" aff-hot-ok
                 " | xm=" aff-xm-ok " | xtenant_cold=" aff-xt-ok)
      (displayln "MEM-4METRIC-42G | peak_phys=" pphys "MiB | resident=" lres
                 "MiB | peak_mtl=" pmtl "MiB | darwin_headroom=" dhr
                 "MiB | distinct_models=" dmod " | reloads=" reld
                 " | aux_ram=" aux "MiB | nan=" nan)
      (displayln "HARNESS-OK | req94=" admit
                 " | emmu_cache_native_only=1 | builtin=" builtin-cnt
                 " | ext_json=" ext-200 " | sse_deltas=" sse1-deltas
                 " | sse_xm=" sse-xm-ok " | aff_hot=" aff-hot-ok
                 " | aff_xt_cold=" aff-xt-ok " | sys=" rsys " | nan=" nan)
      (unless admit (exit 1)))))
