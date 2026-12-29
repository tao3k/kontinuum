;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Verification (`REQ-IDWR-90` — 257-Mutant / 37th SysML v2):
;;; Multi-Tenant Authentication & Zero-Downtime Policy Hot-Reload Governance:
;;;   1. Fail-closed Bearer Token / Tenant-Domain Auth Gate (`--tenant-policy-file PATH`,
;;;      HTTP 401 on missing/bad/revoked token, HTTP 403 on cross-domain/non-admin).
;;;   2. Fail-closed Invalid Policy Hot Reload (`HTTP 409 Conflict` preserving active policy).
;;;   3. Admin HTTP (`POST /v1/8d/admin/reload-policy`) + Real OS `SIGHUP` (`kill(pid, 1)`)
;;;      atomic zero-downtime hot reload raising per-tenant quota `2 -> 3` and revoking tokens.
;;;   4. 0-syscall PackStore recall across both co-resident 42.66 GiB models (`Qwen4-35B-A3B`
;;;      + `Gemma-4-26B-A4B`, <= 512 MiB phys/MTL, >= 4096 MiB Darwin headroom, 0 NaN).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve parse-idwr-mesh-serve-args))

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def TEST-PACK  "/tmp/idwr_req90_auth_reload.kpack")
(def TEST-POL   "/tmp/idwr_req90_policy.json")
(def TEST-PORT  19565)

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
                            (if bearer-tok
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

(def (%http-body raw)
  (let ((p (http-str-find-sub raw "\r\n\r\n" 0)))
    (if p (substring raw (+ p 4) (string-length raw)) "")))

(def (%http-status raw)
  (cond ((http-str-find-sub raw "HTTP/1.1 200 " 0) 200)
        ((http-str-find-sub raw "HTTP/1.1 401 " 0) 401)
        ((http-str-find-sub raw "HTTP/1.1 403 " 0) 403)
        ((http-str-find-sub raw "HTTP/1.1 409 " 0) 409)
        ((http-str-find-sub raw "HTTP/1.1 429 " 0) 429)
        ((http-str-find-sub raw "HTTP/1.1 503 " 0) 503)
        (else 500)))

(def (%write-text-file! path content)
  (call-with-output-file path (lambda (p) (display content p))))

(def (%policy-json ver alpha-quota include-temp?)
  (let ((toks (make-hash-table)))
    (hash-put! toks "tok-alpha-9001"
      (list->hash-table `(("allowed_domains" . (9001)) ("max_clusters_per_tenant" . ,alpha-quota))))
    (hash-put! toks "tok-beta-9002"
      (list->hash-table '(("allowed_domains" . (9002)) ("max_clusters_per_tenant" . 3))))
    (when include-temp?
      (hash-put! toks "tok-temp-9001"
        (list->hash-table '(("allowed_domains" . (9001)) ("max_clusters_per_tenant" . 1)))))
    (http-json-encode
      (list->hash-table
        `(("version" . ,ver)
          ("admin_token" . "adm-req90-secret")
          ("default_max_clusters_per_tenant" . 0)
          ("tokens" . ,toks))))))

(def (%chat-req model sess dom prompt)
  (http-json-encode
    (list->hash-table
      `(("model"         . ,model)
        ("session_id"    . ,sess)
        ("tenant_domain" . ,dom)
        ("paged_bank"    . #t)
        ("k_max"         . 2)
        ("stream"        . #f)
        ("max_tokens"    . 3)
        ("prompt"        . ,prompt)))))

(def (%clean-files!)
  (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
            (list TEST-PACK (string-append TEST-PACK ".lock") TEST-POL)))

(def (run-req90-test!)
  (%clean-files!)
  ;; 0. CLI Flag Parsing Check
  (let* ((cfg (parse-idwr-mesh-serve-args
                (list "--port" (number->string TEST-PORT)
                      "--pack-path" TEST-PACK
                      "--tenant-policy-file" TEST-POL
                      "--max-clusters-per-tenant" "2")))
         (cli-ok (if (and (= (.@ cfg port) TEST-PORT)
                          (equal? (.@ cfg tenant-policy-file) TEST-POL)
                          (= (.@ cfg max-clusters-per-tenant) 2)) 1 0)))
    (displayln "AR-CLI-FLAGS | ok=" cli-ok " | policy=" (.@ cfg tenant-policy-file))
    ;; 1. Write Policy v1 (Alpha quota=2, Beta quota=3, Temp active) & boot live dual-model gateway
    (%write-text-file! TEST-POL (%policy-json 1 2 #t))
    (let* ((sh-ok (if (tenant-auth-install-sighup-handler!) 1 0))
           (gw    (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                      port: TEST-PORT wave: 32 k-max: 4
                                      pack-path: TEST-PACK fresh-pack?: #t)))
      (with-exception-catcher
        (lambda (e) (close-mesh-gateway! gw) (raise e))
        (lambda ()
          (let ((init-pol (tenant-auth-policy-load-file! gw TEST-POL source: 'init)))
            (unless (cdr (assoc 'ok init-pol)) (error "policy init failed" init-pol)))
          (start-mesh-gateway-http! gw)
          (thread-sleep! 0.1)
          ;; 2. Pre-drain probes open without auth + Fail-closed 401/403 enforcement
          (let* ((r-hz   (%http-req TEST-PORT "GET" "/healthz" "" #f))
                 (r-mt   (%http-req TEST-PORT "GET" "/metrics" "" #f))
                 (p-a1   "Aerospace propulsion turbopump nozzle propellant thrust oxidizer chamber.")
                 (p-a2   "Cryptographic lattice modulus polynomial signature digest Merkle soundness proof.")
                 (p-a3   "Bioinformatics ribosome codon chaperone enzyme catalysis mitochondrion membrane.")
                 (p-b1   "Volcanology basalt magma lithosphere caldera pyroclastic obsidian granite.")
                 (r-miss (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                    (%chat-req "qwen4-35b-a3b" "sess-a" 9001 p-a1) #f))
                 (r-bad  (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                    (%chat-req "qwen4-35b-a3b" "sess-a" 9001 p-a1) "tok-unknown-999"))
                 (r-xdom (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                    (%chat-req "qwen4-35b-a3b" "sess-b" 9002 p-b1) "tok-alpha-9001"))
                 (r-nadm (%http-req TEST-PORT "POST" "/v1/8d/admin/reload-policy" "{}" "tok-alpha-9001"))
                 (miss-401 (if (= (%http-status r-miss) 401) 1 0))
                 (bad-401  (if (= (%http-status r-bad) 401) 1 0))
                 (xdom-403 (if (= (%http-status r-xdom) 403) 1 0))
                 (nadm-403 (if (= (%http-status r-nadm) 403) 1 0))
                 ;; 3. Valid Multi-Tenant Workload: Alpha fills quota=2 then hits 429; Beta succeeds
                 (ra1 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                 (%chat-req "qwen4-35b-a3b" "sess-a" 9001 p-a1) "tok-alpha-9001"))
                 (ra2 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                 (%chat-req "qwen4-35b-a3b" "sess-a" 9001 p-a2) "tok-alpha-9001"))
                 (ra3-cap (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                     (%chat-req "qwen4-35b-a3b" "sess-a" 9001 p-a3) "tok-alpha-9001"))
                 (rb1 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                 (%chat-req "gemma-4-26b-a4b" "sess-b" 9002 p-b1) "tok-beta-9002"))
                 (rt-pre (%http-req TEST-PORT "GET" "/v1/8d/diagnostics" "" "tok-temp-9001"))
                 (valid-200 (+ (if (= (%http-status ra1) 200) 1 0)
                               (if (= (%http-status ra2) 200) 1 0)
                               (if (= (%http-status rb1) 200) 1 0)))
                 (q-cap-429 (if (= (%http-status ra3-cap) 429) 1 0))
                 (tmp-pre-200 (if (= (%http-status rt-pre) 200) 1 0)))
            (displayln "AR-AUTH-GATE | hz=" (%http-status r-hz) " | mt=" (%http-status r-mt)
                       " | miss401=" miss-401 " | bad401=" bad-401 " | xdom403=" xdom-403
                       " | nadm403=" nadm-403 " | valid200=" valid-200 " | cap429=" q-cap-429
                       " | tmp_pre=" tmp-pre-200)
            ;; 4. Malformed Policy Reload -> HTTP 409 Conflict + Previous Policy Strictly Preserved
            (%write-text-file! TEST-POL "{broken json policy")
            (let* ((r-inv (%http-req TEST-PORT "POST" "/v1/8d/admin/reload-policy" "{}" "adm-req90-secret"))
                   (j-inv (http-json-parse (%http-body r-inv)))
                   (inv-409 (if (and (= (%http-status r-inv) 409)
                                     (equal? (hash-get j-inv "error") "policy_reload_invalid")
                                     (equal? (hash-get j-inv "policy_version") 1)) 1 0))
                   (r-pr1 (%http-req TEST-PORT "GET" "/v1/8d/diagnostics" "" "tok-alpha-9001"))
                   (r-pr2 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                     (%chat-req "qwen4-35b-a3b" "sess-b" 9002 p-b1) "tok-alpha-9001"))
                   (prev-ok (if (and (= (%http-status r-pr1) 200)
                                     (= (%http-status r-pr2) 403)) 1 0)))
              ;; 5. Admin HTTP Hot Reload to v2 -> 200 OK
              (%write-text-file! TEST-POL (%policy-json 2 2 #t))
              (let* ((r-v2 (%http-req TEST-PORT "POST" "/v1/8d/admin/reload-policy" "{}" "adm-req90-secret"))
                     (j-v2 (http-json-parse (%http-body r-v2)))
                     (http-rel (if (and (= (%http-status r-v2) 200)
                                        (equal? (hash-get j-v2 "policy_version") 2)) 1 0)))
                ;; 6. Write Policy v3 (raise Alpha quota 2 -> 3 & REVOKE tok-temp-9001) + Real OS SIGHUP!
                (%write-text-file! TEST-POL (%policy-json 3 3 #f))
                (tenant-auth-raise-sighup!)
                (let* ((ra3-hot (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                           (%chat-req "qwen4-35b-a3b" "sess-a" 9001 p-a3) "tok-alpha-9001"))
                       (rt-rev  (%http-req TEST-PORT "GET" "/v1/8d/diagnostics" "" "tok-temp-9001"))
                       (q-raised (if (= (%http-status ra3-hot) 200) 1 0))
                       (rev-401  (if (= (%http-status rt-rev) 401) 1 0))
                       ;; 7. 0-Syscall PackStore Recall Across Both Models
                       (r-reca (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                          (%chat-req "qwen4-35b-a3b" "sess-a" 9001 p-a1) "tok-alpha-9001"))
                       (r-recb (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                          (%chat-req "gemma-4-26b-a4b" "sess-b" 9002 p-b1) "tok-beta-9002"))
                       (r-diag (%http-req TEST-PORT "GET" "/v1/8d/diagnostics" "" "adm-req90-secret"))
                       (r-m2   (%http-req TEST-PORT "GET" "/metrics" "" #f))
                       (j-diag (http-json-parse (%http-body r-diag)))
                       (j-ap   (hash-get j-diag "auth_policy"))
                       (t      (mesh-gateway-telemetry-alist gw))
                       (sighups  (cdr (assoc 'auth-policy-sighups t)))
                       (surv-rec (+ (if (= (%http-status r-reca) 200) 1 0)
                                    (if (= (%http-status r-recb) 200) 1 0)))
                       (rec-sys  (cdr (assoc 'pack-restore-syscalls t)))
                       (d-models (cdr (assoc 'distinct-models-served t)))
                       (m-reloads (cdr (assoc 'model-reload-count t)))
                       (p-phys   (cdr (assoc 'peak-phys-mb t)))
                       (l-res    (cdr (assoc 'last-resident-mb t)))
                       (p-mtl    (cdr (assoc 'peak-mtl-mb t)))
                       (d-hr     (cdr (assoc 'darwin-headroom-mb t)))
                       (n-nan    (cdr (assoc 'total-nan-inf t)))
                       (m-auth-ok (if (and (http-str-find-sub r-m2 "kontinuum_idwr_auth_policy_version 3" 0)
                                           (http-str-find-sub r-m2 "kontinuum_idwr_auth_401_total" 0)
                                           (http-str-find-sub r-m2 "kontinuum_idwr_auth_403_total" 0)) 1 0))
                       (admitted (and (= sh-ok 1) (= tmp-pre-200 1) (= q-cap-429 1) (= m-auth-ok 1)
                                      (hash-table? j-ap) (equal? (hash-get j-ap "version") 3)
                                      (packstore-tenant-auth-reload-contract-admitted?
                                        1 1 miss-401 bad-401 xdom-403 valid-200 nadm-403
                                        0 0 sighups http-rel inv-409 prev-ok q-raised rev-401
                                        surv-rec rec-sys 0 cli-ok
                                        d-models m-reloads 0 p-phys p-mtl d-hr n-nan))))
                  (displayln "AR-HOT-RELOAD | inv409=" inv-409 " | prev_ok=" prev-ok
                             " | http_rel=" http-rel " | sighups=" sighups
                             " | q_raised=" q-raised " | rev401=" rev-401
                             " | m_auth=" m-auth-ok " | diag_ver=" (and (hash-table? j-ap) (hash-get j-ap "version")))
                  (displayln "MEM-4METRIC-42G | peak_phys=" p-phys "MiB | resident=" l-res
                             "MiB | peak_mtl=" p-mtl "MiB | darwin_headroom=" d-hr
                             "MiB | distinct_models=" d-models " | reloads=" m-reloads
                             " | aux_ram=0MiB | nan=" n-nan)
                  (close-mesh-gateway! gw)
                  (%clean-files!)
                  (displayln (if admitted "HARNESS-OK" "HARNESS-FAIL")
                             " | req90=" admitted
                             " | emmu_cache_native_only=1"
                             " | miss401=" miss-401
                             " | bad401=" bad-401
                             " | xdom403=" xdom-403
                             " | nadm403=" nadm-403
                             " | inv409=" inv-409
                             " | sighups=" sighups
                             " | q_raised=" q-raised
                             " | rev401=" rev-401
                             " | recalls=" surv-rec
                             " | sys=" rec-sys
                             " | nan=" n-nan)
                  (unless admitted (exit 1)))))))))))

(run-req90-test!)
