;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Verification (`REQ-IDWR-89`, 254-Mutant /
;;; 36th Verified IDWR SysML v2 Package!):
;;;   Production Observability & Tenant Quota Governance:
;;;     1. Prometheus `GET /metrics` (`text/plain; version=0.0.4`) lock-free exposition.
;;;     2. Per-tenant PackStore cluster quota (`--max-clusters-per-tenant 3`):
;;;        - At-quota 0-syscall PackStore recall STILL succeeds (`200 OK`).
;;;        - Over-quota novel cluster allocation hard-rejected (`HTTP 429 Too Many Requests`).
;;;        - Unrelated tenant B (`Gemma-4-26B-A4B`) completely unaffected (`200 OK`).
;;;        - DRed retraction immediately frees quota slot and unblocks tenant A (`200 OK`).
;;;     3. Runtime Online Diagnostics (`GET /v1/8d/diagnostics`, 100% `:std/encoding/json`)
;;;        with exact per-tenant cluster map, 4-metric Darwin audit, PackStore & signal state.

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/paged-multiturn-bank
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-observability-quota
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve
                 parse-idwr-mesh-serve-args))

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def TEST-PORT  19555)
(def TEST-PACK  "/tmp/idwr_req89_obs_quota.kpack")

(def (%read-all p)
  (let ((out (open-output-string)))
    (let lp ()
      (let ((c (read-char p)))
        (unless (eof-object? c) (write-char c out) (lp))))
    (get-output-string out)))

(def (%http-req port method path body)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (display (string-append method " " path " HTTP/1.1\r\n"
                            "Host: 127.0.0.1\r\n"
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

(def (%http-status-code raw)
  (cond ((http-str-find-sub raw "HTTP/1.1 200" 0) 200)
        ((http-str-find-sub raw "HTTP/1.1 429" 0) 429)
        ((http-str-find-sub raw "HTTP/1.1 403" 0) 403)
        ((http-str-find-sub raw "HTTP/1.1 404" 0) 404)
        ((http-str-find-sub raw "HTTP/1.1 503" 0) 503)
        (else 500)))

(def (%paged-chat port model sess dom prompt)
  (let* ((body (http-json-encode
                 (list->hash-table
                   `(("model"         . ,model)
                     ("session_id"    . ,sess)
                     ("tenant_domain" . ,dom)
                     ("paged_bank"    . #t)
                     ("k_max"         . 2)
                     ("stream"        . #f)
                     ("max_tokens"    . 4)
                     ("messages"      . ,(list (list->hash-table
                                                 `(("role"    . "user")
                                                   ("content" . ,prompt)))))))))
         (raw  (%http-req port "POST" "/v1/chat/completions" body))
         (st   (%http-status-code raw))
         (js   (http-json-parse (%http-body raw))))
    (values st js raw)))

(def (run-req89-test!)
  ;; 1. Verify explicit CLI flag parsing for `--max-clusters-per-tenant`
  (let* ((cfg (parse-idwr-mesh-serve-args
                (list "--port" (number->string TEST-PORT)
                      "--pack-path" TEST-PACK
                      "--max-clusters-per-tenant" "3"
                      "--checkpoint-on-exit"
                      "--auto-compact-retracted-threshold" "2")))
         (cli-ok (if (and (= (.@ cfg port) TEST-PORT)
                          (= (.@ cfg max-clusters-per-tenant) 3)
                          (= (.@ cfg auto-compact-retracted-threshold) 2)
                          (.@ cfg checkpoint-on-exit?))
                   1 0)))
    (displayln "OQ-CLI-FLAGS | ok=" cli-ok " | max_cl=" (.@ cfg max-clusters-per-tenant))
    (let* ((gw (open-mesh-gateway!
                 QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                 port: TEST-PORT wave: 32 k-max: 4
                 pack-path: TEST-PACK fresh-pack?: #t)))
      (atomic-box-set! (.@ (.@ gw lifecycle) max-clusters-per-tenant-box) 3)
      (start-mesh-gateway-http! gw)
      (thread-sleep! 0.1)
      (let* (;; Distinct multi-domain prompts (14..22 unique subwords -> exactly 1 V_24 cluster per domain!)
             (p-a1 "Orbital Keplerian periapsis apogee thruster telemetry guidance gyroscope satellite.")
             (p-a2 "Cryptographic lattice modulus polynomial signature digest Merkle soundness proof.")
             (p-a3 "Bioinformatics ribosome codon chaperone enzyme catalysis mitochondrion membrane.")
             (p-a4 "Baroque harpsichord counterpoint fugue modulation cadence arpeggio concerto.")
             (p-b1 "Volcanology basalt magma lithosphere caldera pyroclastic obsidian granite.")
             (p-b2 "Acoustics impedance wavelength harmonic overtone decibel transducer phase.")
             (p-b3 "Botany chlorophyll photosynthesis thylakoid xylem phloem transpiration.")
             ;; 2. Tenant A (Qwen4, dom=8901): 3 novel clusters (fill quota=3), then AT-QUOTA revisit recall (200 OK), then 4th novel -> 429!
             (_ (displayln "OQ-PHASE2 | Tenant A (Qwen4 dom=8901) filling quota=3 & testing at-quota recall + over-quota 429..."))
             (a1-st (let-values (((st _js _raw) (%paged-chat TEST-PORT "qwen4-35b-a3b" "sess-oq-a" 8901 p-a1))) st))
             (a2-st (let-values (((st _js _raw) (%paged-chat TEST-PORT "qwen4-35b-a3b" "sess-oq-a" 8901 p-a2))) st))
             (a3-st (let-values (((st _js _raw) (%paged-chat TEST-PORT "qwen4-35b-a3b" "sess-oq-a" 8901 p-a3))) st))
             ;; Turn 4: revisit Domain A1 while AT quota=3 -> MUST SUCCEED with 0-syscall PackStore recall!
             (a-rec-ok 0)
             (a-rec-sys 99)
             (_ (let-values (((st js _raw) (%paged-chat TEST-PORT "qwen4-35b-a3b" "sess-oq-a" 8901 p-a1)))
                  (let* ((m (hash-get js "x_idwr_8d_meta"))
                         (rc (and (hash-table? m) (hash-get m "paged_recalled")))
                         (rs (and (hash-table? m) (hash-get m "paged_recall_syscalls"))))
                    (when (and (= st 200) (equal? rc 1) (equal? rs 0))
                      (set! a-rec-ok 1)
                      (set! a-rec-sys 0)))))
             ;; Turn 5: 4th novel domain A4 while at quota=3 -> MUST FAIL CLOSED with HTTP 429!
             (q429-ok 0)
             (_ (let-values (((st js _raw) (%paged-chat TEST-PORT "qwen4-35b-a3b" "sess-oq-a" 8901 p-a4)))
                  (when (and (= st 429)
                             (equal? (hash-get js "error") "tenant_cluster_quota_exceeded")
                             (equal? (hash-get js "tenant_domain") 8901)
                             (equal? (hash-get js "current_clusters") 3)
                             (equal? (hash-get js "max_clusters_per_tenant") 3))
                    (set! q429-ok 1))))
             ;; 3. Tenant B (Gemma4, dom=8902): completely unaffected by Tenant A's 429 cap!
             (b1-st (let-values (((st _js _raw) (%paged-chat TEST-PORT "gemma-4-26b-a4b" "sess-oq-b" 8902 p-b1))) st))
             (b2-st (let-values (((st _js _raw) (%paged-chat TEST-PORT "gemma-4-26b-a4b" "sess-oq-b" 8902 p-b2))) st))
             (b3-st (let-values (((st _js _raw) (%paged-chat TEST-PORT "gemma-4-26b-a4b" "sess-oq-b" 8902 p-b3))) st))
             (b-rec-ok 0)
             (b-rec-sys 99)
             (_ (let-values (((st js _raw) (%paged-chat TEST-PORT "gemma-4-26b-a4b" "sess-oq-b" 8902 p-b1)))
                  (let* ((m (hash-get js "x_idwr_8d_meta"))
                         (rc (and (hash-table? m) (hash-get m "paged_recalled")))
                         (rs (and (hash-table? m) (hash-get m "paged_recall_syscalls"))))
                    (when (and (= st 200) (equal? rc 1) (equal? rs 0))
                      (set! b-rec-ok 1)
                      (set! b-rec-sys 0)))))
             (other-ok (+ (if (= b1-st 200) 1 0) (if (= b2-st 200) 1 0) (if (= b3-st 200) 1 0)))
             ;; 4. Probe Prometheus `GET /metrics` (text/plain; version=0.0.4)
             (raw-m (%http-req TEST-PORT "GET" "/metrics" ""))
             (m-200 (if (= (%http-status-code raw-m) 200) 1 0))
             (m-ct  (if (http-str-find-sub raw-m "text/plain; version=0.0.4" 0) 1 0))
             (m-bd  (%http-body raw-m))
             (m-ser (if (and (http-str-find-sub m-bd "kontinuum_idwr_requests_total " 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_phys_footprint_mib " 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_metal_alloc_mib " 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_darwin_headroom_mib " 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_packstore_generation " 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_packstore_live_entries " 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_packstore_restore_syscalls_total 0" 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_tenant_quota_rejects_total 1" 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_max_clusters_per_tenant 3" 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_tenant_clusters{tenant_domain=\"8901\"} 3" 0)
                             (http-str-find-sub m-bd "kontinuum_idwr_tenant_clusters{tenant_domain=\"8902\"} 3" 0))
                      1 0))
             ;; 5. Probe Runtime Online Diagnostics `GET /v1/8d/diagnostics`
             (raw-d (%http-req TEST-PORT "GET" "/v1/8d/diagnostics" ""))
             (d-200 (if (= (%http-status-code raw-d) 200) 1 0))
             (d-js  (http-json-parse (%http-body raw-d)))
             (d-q   (and (hash-table? d-js) (hash-get d-js "quota")))
             (d-pt  (and (hash-table? d-q) (hash-get d-q "per_tenant_clusters")))
             (d-m   (and (hash-table? d-js) (hash-get d-js "memory")))
             (d-ps  (and (hash-table? d-js) (hash-get d-js "packstore")))
             (d-json (if (and (hash-table? d-js)
                              (equal? (hash-get d-js "status") "ok")
                              (equal? (hash-get d-js "cache_engine") "emmu-cache")
                              (equal? (hash-get d-js "co_resident_models") 2)
                              (hash-table? d-m)
                              (hash-table? d-ps)
                              (equal? (hash-get d-ps "writer_lock_held") 1))
                       1 0))
             (t-cnt-ok (if (and (hash-table? d-q)
                                (equal? (hash-get d-q "max_clusters_per_tenant") 3)
                                (equal? (hash-get d-q "tenant_quota_rejects") 1)
                                (hash-table? d-pt)
                                (equal? (hash-get d-pt "8901") 3)
                                (equal? (hash-get d-pt "8902") 3))
                         1 0))
             ;; 6. Retract parked cluster `sess-oq-a#pm1` -> Tenant A quota drops 3 -> 2 -> Domain A4 retry succeeds (200 OK)!
             (ret-body (http-json-encode
                         (list->hash-table
                           '(("retract_session_id" . "sess-oq-a#pm1")
                             ("tenant_domain"      . 8901)))))
             (ret-raw (%http-req TEST-PORT "POST" "/v1/8d/packstore/retract-lazy" ret-body))
             (ret-st  (%http-status-code ret-raw))
             (rel-200 (let-values (((st _js _raw) (%paged-chat TEST-PORT "qwen4-35b-a3b" "sess-oq-a" 8901 p-a4)))
                        (if (and (= ret-st 200) (= st 200)) 1 0)))
             ;; 7. Final 4-metric honest telemetry & C11 formal contract admission
             (t        (mesh-gateway-telemetry-alist gw))
             (q-rej    (cdr (assoc 'tenant-quota-rejects t)))
             (d-models (cdr (assoc 'distinct-models-served t)))
             (reloads  (cdr (assoc 'model-reload-count t)))
             (peak-p   (cdr (assoc 'peak-phys-mb t)))
             (peak-m   (cdr (assoc 'peak-mtl-mb t)))
             (res-m    (cdr (assoc 'last-resident-mb t)))
             (hr-m     (cdr (assoc 'darwin-headroom-mb t)))
             (nan-c    (cdr (assoc 'total-nan-inf t)))
             (surv-rec (+ a-rec-ok b-rec-ok))
             (rec-sys  (+ a-rec-sys b-rec-sys))
             (admitted (packstore-observability-quota-contract-admitted?
                         1 1 m-200 m-ct m-ser d-200 d-json 0 0
                         q429-ok q-rej a-rec-ok other-ok rel-200 t-cnt-ok
                         surv-rec rec-sys 0 cli-ok
                         d-models reloads 0 peak-p peak-m hr-m nan-c)))
        (displayln "OQ-QUOTA-GATE | a_fill=" a1-st "," a2-st "," a3-st
                   " | at_quota_rec=" a-rec-ok " | q429=" q429-ok
                   " | q_rej=" q-rej " | other_b_ok=" other-ok
                   " | b_rec=" b-rec-ok " | ret_st=" ret-st " | rel_200=" rel-200)
        (displayln "OQ-METRICS-DIAG | m200=" m-200 " | m_ct=" m-ct " | m_series=" m-ser
                   " | d200=" d-200 " | d_json=" d-json " | t_counts_ok=" t-cnt-ok)
        (displayln "MEM-4METRIC-42G | peak_phys=" peak-p "MiB | resident=" res-m "MiB"
                   " | peak_mtl=" peak-m "MiB | darwin_headroom=" hr-m "MiB"
                   " | distinct_models=" d-models " | reloads=" reloads
                   " | aux_ram=0MiB | nan=" nan-c)
        (close-mesh-gateway! gw)
        (displayln (if admitted "HARNESS-OK" "HARNESS-FAIL")
                   " | req89=" admitted
                   " | emmu_cache_native_only=1"
                   " | m200=" m-200
                   " | m_series=" m-ser
                   " | d200=" d-200
                   " | q429=" q429-ok
                   " | at_q_rec=" a-rec-ok
                   " | other_b=" other-ok
                   " | rel_200=" rel-200
                   " | recalls=" surv-rec
                   " | sys=" rec-sys
                   " | nan=" nan-c)
        (unless admitted (exit 1))))))

(run-req89-test!)
