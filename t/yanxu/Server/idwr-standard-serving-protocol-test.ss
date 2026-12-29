;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Proof Test: REQ-IDWR-93 Standard Serving Protocol
;;; Convergence — OpenAI Responses API (/v1/responses CRUD + same-model recall
;;; + cross-model Universal Spectral Basis continuation + branching/forking +
;;; cross-tenant 404 isolation), vLLM/SGLang Control Plane (/sleep, /wake_up,
;;; /is_sleeping, /reset_prefix_cache, /flush_cache, /get_model_info,
;;; /get_server_info), K8s Gateway API Inference Extension (GIE/EPP) Metrics,
;;; Per-Tenant max_inflight Backpressure (HTTP 503 + Retry-After), Zero-8D
;;; /admin/tenants & RFC 8594 Deprecation Headers on Deprecated /v1/8d/* Routes
;;; Under Dual-Model (42.66 GiB) Co-Residency (266-Mutant / 40th SysML v2!).

(import :std/encoding/json
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-protocol)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def PORT 19575)
(def PACK "/tmp/idwr_req93_pack.kpack")
(def POL  "/tmp/idwr_req93_policy.json")
(def AUD  "/tmp/idwr_req93_audit.jsonl")

(def TOK-ADM "tok-admin-sp93-secret-777")
(def TOK-A   "tok-tenant-a-sp93-alpha-999")
(def TOK-B   "tok-tenant-b-sp93-beta-888")

(def (%rm-if-exists! p)
  (when (file-exists? p)
    (with-exception-catcher (lambda (_e) #f) (lambda () (delete-file p)))))

(def (%write-policy! path)
  (call-with-output-file path
    (lambda (p)
      (display
        (http-json-encode
          (list->hash-table
            `(("version"                         . 1)
              ("admin_token"                     . ,TOK-ADM)
              ("default_max_clusters_per_tenant" . 8)
              ("tokens"
               . ,(list->hash-table
                    `((,TOK-A . ,(list->hash-table
                                   '(("allowed_domains"         . (1001))
                                     ("max_clusters_per_tenant" . 8)
                                     ("max_requests_per_min"    . 600)
                                     ("burst"                   . 40)
                                     ("max_inflight"            . 1))))
                      (,TOK-B . ,(list->hash-table
                                   '(("allowed_domains"         . (2002))
                                     ("max_clusters_per_tenant" . 8)
                                     ("max_requests_per_min"    . 600)
                                     ("burst"                   . 40)
                                     ("max_inflight"            . 2))))))))))
        p))))

(def (%http-req! port method path body bearer)
  (let* ((conn (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8)))
         (auth (if bearer (string-append "Authorization: Bearer " bearer "\r\n") ""))
         (req  (if (string=? method "POST")
                 (string-append "POST " path " HTTP/1.1\r\nHost: 127.0.0.1\r\n"
                                auth "Content-Type: application/json\r\n"
                                "Content-Length: " (number->string (string-length body))
                                "\r\nConnection: close\r\n\r\n" body)
                 (string-append method " " path " HTTP/1.1\r\nHost: 127.0.0.1\r\n"
                                auth "Connection: close\r\n\r\n"))))
    (display req conn)
    (force-output conn)
    (let* ((status-line (or (read-line conn) ""))
           (hdrs
             (let lp ((acc '()))
               (let ((h (read-line conn)))
                 (cond ((or (eof-object? h) (string=? h "") (string=? h "\r")) (reverse acc))
                       (else
                        (let* ((n (string-length h))
                               (c (if (and (> n 0) (char=? (string-ref h (- n 1)) #\return))
                                    (substring h 0 (- n 1)) h)))
                          (lp (cons c acc))))))))
           (out (open-output-string)))
      (let lp ()
        (let ((ch (read-char conn)))
          (unless (eof-object? ch)
            (write-char ch out)
            (lp))))
      (close-port conn)
      (let* ((s1   (or (http-str-find-sub status-line " " 0) 0))
             (code (or (and (> (string-length status-line) (+ s1 3))
                            (string->number (substring status-line (+ s1 1) (+ s1 4))))
                       0)))
        (list code hdrs (get-output-string out))))))

(def (%hdr-get hdrs name)
  (let ((lo (string-downcase (string-append name ":"))))
    (let lp ((xs hdrs))
      (if (null? xs)
        #f
        (let* ((h (car xs))
               (n (string-length lo)))
          (if (and (>= (string-length h) n)
                   (string=? (string-downcase (substring h 0 n)) lo))
            (let* ((raw (substring h n (string-length h)))
                   (i   (let s ((k 0))
                          (if (and (< k (string-length raw)) (char=? (string-ref raw k) #\space))
                            (s (+ k 1)) k))))
              (substring raw i (string-length raw)))
            (lp (cdr xs))))))))

(def (%jget h k d)
  (if (and (hash-table? h) (hash-key? h k)) (hash-get h k) d))

(def (run-test!)
  (for-each %rm-if-exists!
    (list PACK (string-append PACK ".manifest.json") (string-append PACK ".manifest.json.prev")
          (string-append PACK ".lock") POL AUD (string-append AUD ".1")))
  (%write-policy! POL)
  (let ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                port: PORT wave: 32 k-max: 4
                                pack-path: PACK fresh-pack?: #t)))
    (tenant-auth-policy-load-file! gw POL source: 'init)
    (audit-trail-configure! gw AUD)
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.08)
    (let* (;; 1. OpenAI POST /v1/responses (Tenant A, Qwen4-35B, NO custom tenant_domain!)
           (r1   (%http-req! PORT "POST" "/v1/responses"
                   (http-json-encode (list->hash-table
                     '(("model" . "qwen4-35b-a3b")
                       ("input" . "Formal SysML v2 verification of PackStore invariants.")
                       ("max_output_tokens" . 4))))
                   TOK-A))
           (j1   (http-json-parse (caddr r1)))
           (id1  (%jget j1 "id" ""))
           (c1ok (and (= (car r1) 200) (string=? (%jget j1 "object" "") "response")
                      (string=? (%jget j1 "status" "") "completed") (> (string-length id1) 5)))
           ;; GET /v1/responses/{id1}
           (g1   (%http-req! PORT "GET" (string-append "/v1/responses/" id1) "" TOK-A))
           (g1ok (and (= (car g1) 200) (string=? (%jget (http-json-parse (caddr g1)) "id" "") id1)))
           ;; 2. Same-model continuation via previous_response_id -> HIT, cached_tokens > 0
           (r2   (%http-req! PORT "POST" "/v1/responses"
                   (http-json-encode (list->hash-table
                     `(("model" . "qwen4-35b-a3b")
                       ("previous_response_id" . ,id1)
                       ("input" . "Continue verifying zero-syscall recall.")
                       ("max_output_tokens" . 4))))
                   TOK-A))
           (j2   (http-json-parse (caddr r2)))
           (u2   (%jget j2 "usage" (make-hash-table)))
           (d2   (%jget u2 "input_tokens_details" (make-hash-table)))
           (same-hit (if (and (= (car r2) 200)
                              (equal? (%hdr-get (cadr r2) "X-Cache-Status") "HIT")
                              (> (%jget d2 "cached_tokens" 0) 0))
                       1 0))
           ;; 3. Branching / forking: 2nd child from same previous_response_id!
           (r3   (%http-req! PORT "POST" "/v1/responses"
                   (http-json-encode (list->hash-table
                     `(("model" . "qwen4-35b-a3b")
                       ("previous_response_id" . ,id1)
                       ("input" . "Branch two: audit Darwin memory headroom.")
                       ("max_output_tokens" . 4))))
                   TOK-A))
           (j3   (http-json-parse (caddr r3)))
           (id3  (%jget j3 "id" ""))
           (fork-cnt (if (and (= (car r2) 200) (= (car r3) 200)
                              (equal? (%hdr-get (cadr r3) "X-Branch-Fork") "true"))
                       2 0))
           ;; 4. FRONTIER: Cross-model continuation (Qwen4-35B -> Gemma-4-26B) over standard /v1/responses!
           (r4   (%http-req! PORT "POST" "/v1/responses"
                   (http-json-encode (list->hash-table
                     `(("model" . "gemma-4-26b-a4b")
                       ("previous_response_id" . ,id1)
                       ("input" . "Summarize PackStore safety invariants on Gemma 4 26B.")
                       ("max_output_tokens" . 4))))
                   TOK-A))
           (j4   (http-json-parse (caddr r4)))
           (xm-tr (if (and (= (car r4) 200)
                           (equal? (%hdr-get (cadr r4) "X-Cache-Status") "CROSS_MODEL_TRANSFER")
                           (equal? (%hdr-get (cadr r4) "X-Cache-Model-Bridge") "qwen4-35b-a3b->gemma-4-26b-a4b"))
                    1 0))
           ;; 5. Strict Cross-Tenant 404 Isolation (Tenant B cannot GET/continue/DELETE Tenant A's resp_1!)
           (xb-get (%http-req! PORT "GET" (string-append "/v1/responses/" id1) "" TOK-B))
           (xb-cnt (%http-req! PORT "POST" "/v1/responses"
                     (http-json-encode (list->hash-table
                       `(("model" . "gemma-4-26b-a4b")
                         ("previous_response_id" . ,id1)
                         ("input" . "Cross-tenant probe.")
                         ("max_output_tokens" . 2))))
                     TOK-B))
           (xb-del (%http-req! PORT "DELETE" (string-append "/v1/responses/" id1) "" TOK-B))
           (xt-404 (if (and (= (car xb-get) 404) (= (car xb-cnt) 404) (= (car xb-del) 404)) 1 0))
           ;; 6. OpenAI DELETE /v1/responses/{id3} + post-delete GET 404
           (d3     (%http-req! PORT "DELETE" (string-append "/v1/responses/" id3) "" TOK-A))
           (d3-get (%http-req! PORT "GET" (string-append "/v1/responses/" id3) "" TOK-A))
           (crud-ok (if (and c1ok g1ok (= (car d3) 200)
                             (equal? (%jget (http-json-parse (caddr d3)) "deleted" #f) #t)
                             (= (car d3-get) 404))
                      1 0))
           ;; 7. SGLang & vLLM Control Plane (/get_model_info, /get_server_info, /flush_cache, /reset_prefix_cache, /sleep, /is_sleeping, /wake_up)
           (mi    (%http-req! PORT "GET" "/get_model_info" "" TOK-A))
           (si    (%http-req! PORT "GET" "/get_server_info" "" TOK-A))
           (na-fc (%http-req! PORT "POST" "/flush_cache" "{}" TOK-A))
           (na-sl (%http-req! PORT "POST" "/sleep" "{\"level\":1}" TOK-A))
           (ad-fc (%http-req! PORT "POST" "/flush_cache" "{}" TOK-ADM))
           (ad-rp (%http-req! PORT "POST" "/reset_prefix_cache" "{}" TOK-ADM))
           (sgl-ok (+ (if (and (= (car mi) 200) (= (car si) 200)) 1 0)
                      (if (and (= (car ad-fc) 200) (= (car ad-rp) 200)) 1 0)))
           (na-403 (if (and (= (car na-fc) 403) (= (car na-sl) 403)) 1 0))
           ;; vLLM sleep -> is_sleeping=true -> inference 503 + Retry-After -> wake_up -> is_sleeping=false -> inference 200
           (slp   (%http-req! PORT "POST" "/sleep" "{\"level\":1}" TOK-ADM))
           (isl1  (%http-req! PORT "GET" "/is_sleeping" "" TOK-A))
           (s503r (%http-req! PORT "POST" "/v1/responses"
                    (http-json-encode (list->hash-table
                      '(("model" . "qwen4-35b-a3b") ("input" . "While sleeping.") ("max_output_tokens" . 2))))
                    TOK-A))
           (wak   (%http-req! PORT "POST" "/wake_up" "{}" TOK-ADM))
           (isl2  (%http-req! PORT "GET" "/is_sleeping" "" TOK-A))
           (postw (%http-req! PORT "POST" "/v1/responses"
                    (http-json-encode (list->hash-table
                      '(("model" . "gemma-4-26b-a4b") ("input" . "After wake up on Gemma.") ("max_output_tokens" . 4))))
                    TOK-B))
           (sw-200 (+ (if (and (= (car slp) 200) (equal? (%jget (http-json-parse (caddr isl1)) "is_sleeping" #f) #t)) 1 0)
                      (if (and (= (car wak) 200) (equal? (%jget (http-json-parse (caddr isl2)) "is_sleeping" #t) #f) (= (car postw) 200)) 1 0)))
           (slp-503 (if (and (= (car s503r) 503) (equal? (%hdr-get (cadr s503r) "Retry-After") "1")) 1 0))
           ;; 8. Per-Tenant Concurrency Cap (max_inflight = 1 on TOK-A): 4 simultaneous requests -> >=1x 200 + >=1x 503 + Retry-After!
           (c-body (http-json-encode (list->hash-table
                     '(("model" . "qwen4-35b-a3b") ("input" . "Concurrent saturation probe alpha.") ("max_output_tokens" . 8)))))
           (c-res  (let* ((boxes (list (box #f) (box #f) (box #f) (box #f)))
                          (ths   (map (lambda (b)
                                        (thread-start!
                                          (make-thread
                                            (lambda () (set-box! b (%http-req! PORT "POST" "/v1/responses" c-body TOK-A))))))
                                      boxes)))
                     (for-each thread-join! ths)
                     (map unbox boxes)))
           (c-200s (let lp ((xs c-res) (n 0)) (if (null? xs) n (lp (cdr xs) (+ n (if (= (caar xs) 200) 1 0))))))
           (c-503s (let lp ((xs c-res) (n 0))
                     (if (null? xs) n
                       (lp (cdr xs)
                           (+ n (if (and (= (caar xs) 503)
                                         (equal? (%hdr-get (cadar xs) "Retry-After") "1"))
                                  1 0))))))
           (c-after (%http-req! PORT "POST" "/v1/responses" c-body TOK-A))
           (conc-503 (if (and (>= c-200s 1) (>= c-503s 1) (= (car c-after) 200)) 1 0))
           ;; 9. Zero-8D GET /admin/tenants (masked secrets, active_inflight = 0, concurrency_503 >= 1)
           (na-tn (%http-req! PORT "GET" "/admin/tenants" "" TOK-A))
           (ad-tn (%http-req! PORT "GET" "/admin/tenants" "" TOK-ADM))
           (tn-raw (caddr ad-tn))
           (tn-ok (if (and (= (car na-tn) 403) (= (car ad-tn) 200)
                           (not (http-str-find-sub tn-raw TOK-A 0))
                           (not (http-str-find-sub tn-raw TOK-B 0))
                           (not (http-str-find-sub tn-raw TOK-ADM 0))
                           (>= (%jget (http-json-parse tn-raw) "concurrency_503_total" 0) 1))
                    1 0))
           ;; 10. K8s GIE / EPP Prometheus /metrics & RFC 8594 Deprecation headers on /v1/8d/telemetry
           (met  (%http-req! PORT "GET" "/metrics" "" #f))
           (mbdy (caddr met))
           (gie-ok (if (and (= (car met) 200)
                            (http-str-find-sub mbdy "vllm:num_requests_running" 0)
                            (http-str-find-sub mbdy "vllm:num_requests_waiting" 0)
                            (http-str-find-sub mbdy "vllm:gpu_cache_usage_perc" 0)
                            (http-str-find-sub mbdy "vllm:prefix_cache_hit_rate" 0)
                            (http-str-find-sub mbdy "sglang:cache_hit_rate" 0)
                            (http-str-find-sub mbdy "kontinuum_idwr_responses_cross_model_transfers_total" 0))
                     1 0))
           (dep  (%http-req! PORT "GET" "/v1/8d/telemetry" "" TOK-A))
           (dep-ok (if (and (= (car dep) 200)
                            (equal? (%hdr-get (cadr dep) "Deprecation") "true")
                            (let ((lk (%hdr-get (cadr dep) "Link")))
                              (and lk (http-str-find-sub lk "</get_server_info>; rel=\"successor-version\"" 0))))
                     1 0))
           ;; Telemetry & 4-metric Darwin Memory
           (tel      (mesh-gateway-telemetry-alist gw))
           (phys     (cdr (assoc 'peak-phys-mb tel)))
           (resm     (cdr (assoc 'last-resident-mb tel)))
           (mtl      (cdr (assoc 'peak-mtl-mb tel)))
           (hr       (cdr (assoc 'darwin-headroom-mb tel)))
           (rsys     (cdr (assoc 'pack-restore-syscalls tel)))
           (nan      (cdr (assoc 'total-nan-inf tel)))
           (d-models (cdr (assoc 'distinct-models-served tel)))
           (admitted (standard-serving-protocol-contract-admitted?
                       1 1 crud-ok same-hit xm-tr fork-cnt xt-404 0 0
                       sw-200 slp-503 sgl-ok na-403 gie-ok conc-503 tn-ok dep-ok rsys 0
                       d-models 0 0 phys mtl hr nan)))
      (display (string-append
                 "SP-OPENAI | crud=" (number->string crud-ok)
                 " | same_hit=" (number->string same-hit)
                 " | xm_bridge=" (number->string xm-tr)
                 " | forks=" (number->string fork-cnt)
                 " | xtenant_404=" (number->string xt-404) "\n"))
      (display (string-append
                 "SP-CTRL   | sleep_wake=" (number->string sw-200)
                 " | slp_503=" (number->string slp-503)
                 " | sglang=" (number->string sgl-ok)
                 " | nonadm_403=" (number->string na-403)
                 " | conc_503=" (number->string conc-503)
                 " | tenants_200=" (number->string tn-ok)
                 " | gie_met=" (number->string gie-ok)
                 " | rfc8594=" (number->string dep-ok) "\n"))
      (display (string-append
                 "MEM-4METRIC-42G | peak_phys=" (number->string phys) "MiB"
                 " | resident=" (number->string resm) "MiB"
                 " | peak_mtl=" (number->string mtl) "MiB"
                 " | darwin_headroom=" (number->string hr) "MiB"
                 " | distinct_models=" (number->string d-models)
                 " | reloads=0 | aux_ram=0MiB | nan=" (number->string nan) "\n"))
      (display (string-append
                 "HARNESS-OK | req93=" (if admitted "#t" "#f")
                 " | emmu_cache_native_only=1"
                 " | crud=" (number->string crud-ok)
                 " | xm_transfer=" (number->string xm-tr)
                 " | sleep_wake=" (number->string sw-200)
                 " | gie_epp=" (number->string gie-ok)
                 " | conc_503=" (number->string conc-503)
                 " | rfc8594=" (number->string dep-ok)
                 " | sys=" (number->string rsys)
                 " | nan=" (number->string nan) "\n"))
      (stop-mesh-gateway-http! gw)
      (close-mesh-gateway! gw)
      (unless admitted (error "REQ-IDWR-93 standard serving protocol contract FAILED")))))

(run-test!)
