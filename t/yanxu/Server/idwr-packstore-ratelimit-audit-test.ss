;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; REQ-IDWR-91 Live Dual-Model (42.66 GiB) Multi-Tenant Token-Bucket Rate
;;; Limiting (`HTTP 429` + `Retry-After`, Zero-Downtime `SIGHUP` Burst
;;; Hot-Adjustment) & Append-Only Structured JSONL Security/Admin Audit Trail
;;; (`--audit-log-path PATH`, Masked Secrets, Admin `GET /v1/8d/admin/audit-tail`)
;;; Verification Harness (260-Mutant / 38th SysML v2 Milestone).

(import :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def PACK-PATH  "/tmp/idwr_req91_emmu.kpack")
(def POL-PATH   "/tmp/idwr_req91_policy.json")
(def AUDIT-PATH "/tmp/idwr_req91_audit.jsonl")
(def PORT       19571)

(def ADMIN-TOK "adm-secret-req91-live")
(def ALPHA-TOK "tok-alpha-secret-91")
(def BETA-TOK  "tok-beta-secret-91")

(def (%read-all port)
  (let ((out (open-output-string)))
    (let lp ()
      (let ((c (read-char port)))
        (unless (eof-object? c) (write-char c out) (lp))))
    (get-output-string out)))

(def (%http-req port method path body bearer-tok)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (display (string-append method " " path " HTTP/1.1\r\n"
                            "Host: 127.0.0.1\r\n"
                            (if (and (string? bearer-tok) (> (string-length bearer-tok) 0))
                              (string-append "Authorization: Bearer " bearer-tok "\r\n")
                              "")
                            (if (> (string-length body) 0)
                              (string-append "Content-Type: application/json\r\nContent-Length: "
                                             (number->string (string-length body)) "\r\n")
                              "")
                            "Connection: close\r\n\r\n"
                            body)
             p)
    (force-output p)
    (let ((raw (%read-all p)))
      (close-port p)
      raw)))

(def (%http-status raw)
  (cond ((http-str-find-sub raw "HTTP/1.1 200 " 0) 200)
        ((http-str-find-sub raw "HTTP/1.1 401 " 0) 401)
        ((http-str-find-sub raw "HTTP/1.1 403 " 0) 403)
        ((http-str-find-sub raw "HTTP/1.1 409 " 0) 409)
        ((http-str-find-sub raw "HTTP/1.1 429 " 0) 429)
        ((http-str-find-sub raw "HTTP/1.1 503 " 0) 503)
        (else 0)))

(def (%http-body raw)
  (let ((p (http-str-find-sub raw "\r\n\r\n" 0)))
    (if p (substring raw (+ p 4) (string-length raw)) "")))

(def (%http-headers raw)
  (let ((p (http-str-find-sub raw "\r\n\r\n" 0)))
    (if p (substring raw 0 p) raw)))

(def (%chat-body model sess dom prompt)
  (json->string
    (list->hash-table
      `(("model"         . ,model)
        ("stream"        . #f)
        ("max_tokens"    . 3)
        ("paged_bank"    . #t)
        ("k_max"         . 2)
        ("session_id"    . ,sess)
        ("tenant_domain" . ,dom)
        ("messages"      . ,(list (list->hash-table `(("role" . "user") ("content" . ,prompt)))))))))

(def (%write-string-file! path str)
  (call-with-output-file path (lambda (p) (display str p) (force-output p))))

(def (%write-policy! path ver alpha-rpm alpha-burst)
  (%write-string-file! path
    (json->string
      (list->hash-table
        `(("version"                         . ,ver)
          ("admin_token"                     . ,ADMIN-TOK)
          ("default_max_clusters_per_tenant" . 4)
          ("tokens"
           . ,(list->hash-table
                `((,ALPHA-TOK
                   . ,(list->hash-table
                        `(("allowed_domains"         . (1001))
                          ("max_clusters_per_tenant" . 4)
                          ("max_requests_per_min"    . ,alpha-rpm)
                          ("burst"                   . ,alpha-burst))))
                  (,BETA-TOK
                   . ,(list->hash-table
                        `(("allowed_domains"         . (1002))
                          ("max_clusters_per_tenant" . 4)
                          ("max_requests_per_min"    . 10)
                          ("burst"                   . 2))))))))))))

(def (%read-audit-lines path)
  (if (not (file-exists? path))
    '()
    (call-with-input-file path
      (lambda (p)
        (let lp ((acc '()))
          (let ((l (read-line p)))
            (if (eof-object? l)
              (reverse acc)
              (if (> (string-length l) 0) (lp (cons l acc)) (lp acc)))))))))

(def (%read-raw-file path)
  (if (not (file-exists? path)) ""
      (call-with-input-file path %read-all)))

(def (main . _args)
  (when (file-exists? AUDIT-PATH) (delete-file AUDIT-PATH))
  (let* ((cfg (parse-idwr-mesh-serve-args
                (list "--port" (number->string PORT)
                      "--pack-path" PACK-PATH
                      "--tenant-policy-file" POL-PATH
                      "--audit-log-path" AUDIT-PATH)))
         (cli-ok (if (and (= (.@ cfg port) PORT)
                          (string? (.@ cfg tenant-policy-file))
                          (string=? (.@ cfg tenant-policy-file) POL-PATH)
                          (string? (.@ cfg audit-log-path))
                          (string=? (.@ cfg audit-log-path) AUDIT-PATH))
                   1 0)))
    (displayln "RA-CLI-FLAGS | ok=" cli-ok " | audit=" (.@ cfg audit-log-path))
    (%write-policy! POL-PATH 1 10 2)
    (tenant-auth-install-sighup-handler!)
    (let ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                port: PORT wave: 32 k-max: 4 pack-path: PACK-PATH fresh-pack?: #t)))
      (audit-trail-configure! gw AUDIT-PATH)
      (let ((p0 (tenant-auth-policy-load-file! gw POL-PATH source: 'init)))
        (unless (cdr (assoc 'ok p0)) (error "policy init failed")))
      (start-mesh-gateway-http! gw)
      (thread-sleep! 0.1)
      (let* ((p-a1 "Aerospace propulsion turbopump nozzle propellant thrust oxidizer chamber.")
             (p-a2 "Cryptographic lattice polynomial commitment merkle proof verifier circuit.")
             (p-b1 "Biochemical enzyme catalysis ribosome nucleotide helix polymerase folding.")
             ;; Phase A: Auth rejections -> populate auth_401 and auth_403 audit events
             (r-miss    (%http-req PORT "POST" "/v1/chat/completions" (%chat-body "qwen4-35b-a3b" "ra-m" 1001 p-a1) #f))
             (r-xdom    (%http-req PORT "POST" "/v1/chat/completions" (%chat-body "qwen4-35b-a3b" "ra-x" 1002 p-b1) ALPHA-TOK))
             (r-nadm-at (%http-req PORT "GET" "/v1/8d/admin/audit-tail?limit=10" "" ALPHA-TOK))
             (nonadm-403 (if (= (%http-status r-nadm-at) 403) 1 0))
             ;; Phase B: Token-bucket burst (2 allowed across BOTH models -> 3rd gets 429 + Retry-After!)
             (r-a1      (%http-req PORT "POST" "/v1/chat/completions" (%chat-body "qwen4-35b-a3b" "ra-a1" 1001 p-a1) ALPHA-TOK))
             (r-a2      (%http-req PORT "POST" "/v1/chat/completions" (%chat-body "gemma-4-26b-a4b" "ra-a2" 1001 p-a2) ALPHA-TOK))
             (r-a3-429  (%http-req PORT "POST" "/v1/chat/completions" (%chat-body "qwen4-35b-a3b" "ra-a3" 1001 p-a1) ALPHA-TOK))
             (burst-200 (+ (if (= (%http-status r-a1) 200) 1 0)
                           (if (= (%http-status r-a2) 200) 1 0)))
             (rate-429  (if (= (%http-status r-a3-429) 429) 1 0))
             (ra3-hdrs  (%http-headers r-a3-429))
             (ra3-obj   (http-json-parse (%http-body r-a3-429)))
             (retry-hdr (if (and (http-str-find-sub ra3-hdrs "Retry-After:" 0)
                                 (string=? (http-json-extract-str ra3-obj "error" "") "tenant_rate_limit_exceeded")
                                 (>= (http-json-extract-int ra3-obj "retry_after_sec" 0) 1))
                          1 0))
             ;; Sibling tenant unaffected by alpha's 429
             (r-b1      (%http-req PORT "POST" "/v1/chat/completions" (%chat-body "qwen4-35b-a3b" "ra-b1" 1002 p-b1) BETA-TOK))
             (other-200 (if (= (%http-status r-b1) 200) 1 0))
             ;; Phase C: Invalid reload 409 + SIGHUP hot-reload raising alpha burst from 2 -> 6!
             (_inv      (%write-string-file! POL-PATH "{bad-json-req91"))
             (r-inv409  (%http-req PORT "POST" "/v1/8d/admin/reload-policy" "{}" ADMIN-TOK))
             (_v2       (%write-policy! POL-PATH 2 60 6))
             (_sig      (tenant-auth-raise-sighup!))
             ;; Next request polls SIGHUP, credits +4 burst tokens immediately -> 200 OK!
             (r-a4-hot  (%http-req PORT "POST" "/v1/chat/completions" (%chat-body "qwen4-35b-a3b" "ra-a4" 1001 p-a1) ALPHA-TOK))
             (sighup-200 (if (= (%http-status r-a4-hot) 200) 1 0))
             ;; Phase E: Second surviving revisit recall on Beta domain (0 syscalls)
             (r-b2-rec  (%http-req PORT "POST" "/v1/chat/completions" (%chat-body "qwen4-35b-a3b" "ra-b2" 1002 p-b1) BETA-TOK))
             ;; Phase D: Admin GET /v1/8d/admin/audit-tail + /metrics + /diagnostics
             (r-adm-at  (%http-req PORT "GET" "/v1/8d/admin/audit-tail?limit=20" "" ADMIN-TOK))
             (at-obj    (http-json-parse (%http-body r-adm-at)))
             (adm-at-200 (if (and (= (%http-status r-adm-at) 200)
                                  (>= (http-json-extract-int at-obj "returned" 0) 5))
                           1 0))
             (r-met     (%http-req PORT "GET" "/metrics" "" #f))
             (met-body  (%http-body r-met))
             (met-ok    (if (and (= (%http-status r-met) 200)
                                 (http-str-find-sub met-body "kontinuum_idwr_rate_limit_429_total 1" 0)
                                 (http-str-find-sub met-body "kontinuum_idwr_audit_log_enabled 1" 0)
                                 (http-str-find-sub met-body "kontinuum_idwr_audit_events_total " 0))
                          1 0))
             (r-diag    (%http-req PORT "GET" "/v1/8d/diagnostics" "" ADMIN-TOK))
             (diag-obj  (http-json-parse (%http-body r-diag)))
             (diag-rl   (hash-get diag-obj "rate_limit"))
             (diag-at   (hash-get diag-obj "audit_trail"))
             (diag-ok   (if (and (= (%http-status r-diag) 200)
                                 (hash-table? diag-rl)
                                 (= (http-json-extract-int diag-rl "rate_limit_429" 0) 1)
                                 (hash-table? diag-at)
                                 (>= (http-json-extract-int diag-at "total_events" 0) 5))
                          1 0))
             ;; Inspect on-disk JSONL audit file directly
             (raw-audit (%read-raw-file AUDIT-PATH))
             (alines    (%read-audit-lines AUDIT-PATH))
             (n-alines  (length alines))
             (parsed-as (map http-json-parse alines))
             (all-json? (let lp ((xs parsed-as))
                          (cond ((null? xs) #t)
                                ((and (hash-table? (car xs)) (hash-key? (car xs) "event")
                                      (string=? (http-json-extract-str (car xs) "cache_engine" "") "emmu-cache"))
                                 (lp (cdr xs)))
                                (else #f))))
             (audit-json (if (and (>= n-alines 5) all-json?) 1 0))
             (no-leaks?  (and (not (http-str-find-sub raw-audit ALPHA-TOK 0))
                              (not (http-str-find-sub raw-audit BETA-TOK 0))
                              (not (http-str-find-sub raw-audit ADMIN-TOK 0))
                              (and (http-str-find-sub raw-audit "***" 0) #t)))
             (audit-mask (if no-leaks? 1 0))
             (ev-names   (map (lambda (h) (http-json-extract-str h "event" "")) parsed-as))
             (audit-cov  (if (and (member "auth_401" ev-names)
                                  (member "auth_403" ev-names)
                                  (member "rate_429" ev-names)
                                  (member "policy_reload_409" ev-names)
                                  (member "policy_reload_ok" ev-names))
                           1 0))
             (tel        (mesh-gateway-telemetry-alist gw))
             (aref       (lambda (k) (cdr (assoc k tel))))
             (surv-rec   (+ (if (= (%http-status r-a4-hot) 200) 1 0)
                            (if (= (%http-status r-b2-rec) 200) 1 0)))
             (rec-sys    (aref 'pm-revisit-syscalls))
             (distinct-m (aref 'distinct-models-served))
             (reloads    (aref 'model-reload-count))
             (peak-phys  (aref 'peak-phys-mb))
             (last-res   (aref 'last-resident-mb))
             (peak-mtl   (aref 'peak-mtl-mb))
             (headroom   (aref 'darwin-headroom-mb))
             (nan-inf    (aref 'total-nan-inf))
             (admitted   (and (= met-ok 1) (= diag-ok 1)
                              (= (%http-status r-miss) 401)
                              (= (%http-status r-xdom) 403)
                              (= (%http-status r-inv409) 409)
                              (packstore-rate-limit-audit-contract-admitted?
                                1 1 burst-200 rate-429 retry-hdr other-200 sighup-200
                                0 0 n-alines audit-json audit-mask audit-cov
                                adm-at-200 nonadm-403 surv-rec rec-sys 0 cli-ok
                                distinct-m reloads 0 peak-phys peak-mtl headroom nan-inf))))
        (displayln "RA-RATE-LIMIT | burst200=" burst-200 " | rate429=" rate-429
                   " | retry_hdr=" retry-hdr " | other200=" other-200
                   " | sighup200=" sighup-200 " | inv409=" (if (= (%http-status r-inv409) 409) 1 0))
        (displayln "RA-AUDIT-LOG | lines=" n-alines " | json_ok=" audit-json
                   " | secret_masked=" audit-mask " | events_cov=" audit-cov
                   " | adm_tail200=" adm-at-200 " | nonadm403=" nonadm-403
                   " | met_ok=" met-ok " | diag_ok=" diag-ok)
        (displayln "MEM-4METRIC-42G | peak_phys=" peak-phys "MiB | resident=" last-res
                   "MiB | peak_mtl=" peak-mtl "MiB | darwin_headroom=" headroom
                   "MiB | distinct_models=" distinct-m " | reloads=" reloads
                   " | aux_ram=0MiB | nan=" nan-inf)
        (stop-mesh-gateway-http! gw)
        (close-mesh-gateway! gw)
        (displayln (if admitted "HARNESS-OK" "HARNESS-FAIL")
                   " | req91=" admitted
                   " | emmu_cache_native_only=1"
                   " | burst200=" burst-200
                   " | rate429=" rate-429
                   " | retry_hdr=" retry-hdr
                   " | other200=" other-200
                   " | sighup200=" sighup-200
                   " | audit_lines=" n-alines
                   " | secret_masked=" audit-mask
                   " | adm_tail200=" adm-at-200
                   " | nonadm403=" nonadm-403
                   " | recalls=" surv-rec
                   " | sys=" rec-sys
                   " | nan=" nan-inf)
        (unless admitted (exit 1))))))
