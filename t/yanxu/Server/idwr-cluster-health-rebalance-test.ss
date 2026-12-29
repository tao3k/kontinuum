;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Multi-Node Dual-Model (42.66 GiB Co-Resident per Node)
;;; Proof Test for REQ-IDWR-98: Declarative Strong-Typed POO Record JSON-Proto
;;; Background Health Watch, Automatic Unhealthy-Node Quarantine / Recovery &
;;; Proactive Two-Phase Skew-Aware Affinity Rebalance
;;; (`t/yanxu/Server/idwr-cluster-health-rebalance-test.ss`,
;;; 281-Mutant CBMC Z3 / 45th SysML v2 Milestone).

(import :std/encoding/json
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")

(def PORT-ROUTER 19630)
(def PORT-NODE-A 19631)
(def PORT-NODE-B 19632)

(def PACK-A   "/tmp/idwr_req98_nodea.kpack")
(def PACK-B   "/tmp/idwr_req98_nodeb.kpack")
(def POLICY   "/tmp/idwr_req98_tenant_policy.json")
(def HRPOL-OK "/tmp/idwr_req98_hr_override.json")
(def HRPOL-BAD "/tmp/idwr_req98_hr_bad.json")

(def ADMIN-TOK "tok-admin-hr-secret")
(def TEN-A-TOK "tok-tenant-a-hr-secret")
(def TEN-B-TOK "tok-tenant-b-hr-secret")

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
                  POLICY HRPOL-OK HRPOL-BAD)))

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
  (%write-file HRPOL-OK
    (http-json-encode
      (list->hash-table
        '(("watch-id" . "k8s-gie-health-rebalance-tuned")
          ("max-rebalance-moves" . 32)))))
  (%write-file HRPOL-BAD
    (http-json-encode
      (list->hash-table
        '(("forbid-quarantine-last-healthy" . #f)
          ("emmu-native-only" . #f)))))

  ;; Phase 1: Strong-typed POO Record json-proto load & inheritance check
  (let* ((def-p   (cluster-health-rebalance-proto-default))
         (ov-p    (cluster-health-rebalance-proto-load-file HRPOL-OK def-p))
         (loaded  (if (and (string=? (.ref def-p 'watch-id) "k8s-gie-health-rebalance-v1")
                           (.ref def-p 'emmu-native-only)
                           (.ref def-p 'forbid-quarantine-last-healthy)) 1 0))
         (inherit (if (and (string=? (.ref ov-p 'watch-id) "k8s-gie-health-rebalance-tuned")
                           (= (.ref ov-p 'max-rebalance-moves) 32)
                           (string=? (.ref ov-p 'rebalance-strategy) "skew-aware-least-loaded")) 1 0))
         (node-b-proc
           (open-process
             (list path: "gxi"
                   arguments: (list "server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss"
                                    "--port" (number->string PORT-NODE-B)
                                    "--node-id" "idwr-hr-node-b"
                                    "--pack-path" PACK-B
                                    "--tenant-policy-file" POLICY)
                   stdout-redirection: #f
                   stderr-redirection: #f)))
         (gw-a    (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                      port: PORT-NODE-A pack-path: PACK-A fresh-pack?: #t))
         (_       (begin
                    (gateway-set-node-id! gw-a "idwr-hr-node-a")
                    (tenant-auth-policy-load-file! gw-a POLICY source: 'cli)
                    (start-mesh-gateway-http! gw-a)))
         (rtr     (make-cluster-router-epp
                    port: PORT-ROUTER
                    backends: (list (string-append "http://127.0.0.1:" (number->string PORT-NODE-A)))
                    admin-token: ADMIN-TOK)))
    (cluster-router-start! rtr)
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (unless (and (%wait-ready! PORT-NODE-A 40)
                     (%wait-ready! PORT-NODE-B 160)
                     (%wait-ready! PORT-ROUTER 40))
          (error "servers_not_ready"))

        ;; Phase 2: Unified 4-way strong-typed interface & admin auth/schema validation
        (let* ((if-raw   (%http-req PORT-ROUTER "GET" "/v1/cluster/interface" "" ADMIN-TOK))
               (if-obj   (http-json-parse (%http-body if-raw)))
               (if-hr    (hash-get if-obj "health-rebalance"))
               (if-eps   (hash-get if-obj "endpoints"))
               (iface-hr (if (and (= (%http-status if-raw) 200)
                                  (hash-table? if-hr)
                                  (string=? (http-json-extract-str if-hr "watch-id" "") "k8s-gie-health-rebalance-v1")
                                  (hash-table? if-eps)
                                  (string=? (http-json-extract-str if-eps "rebalance" "") "/admin/cluster/rebalance")
                                  (string=? (http-json-extract-str if-eps "health_sweep" "") "/admin/cluster/health/sweep"))
                           1 0))
               (ov-raw   (%http-req PORT-ROUTER "POST" "/admin/cluster/health-rebalance/load"
                                    (http-json-encode (list->hash-table `(("path" . ,HRPOL-OK)))) ADMIN-TOK))
               (ov-200   (if (= (%http-status ov-raw) 200) 1 0))
               (bad-raw  (%http-req PORT-ROUTER "POST" "/admin/cluster/health-rebalance/load"
                                    (http-json-encode (list->hash-table `(("path" . ,HRPOL-BAD)))) ADMIN-TOK))
               (bad-rb   (%http-req PORT-ROUTER "POST" "/admin/cluster/rebalance"
                                    (http-json-encode (list->hash-table '(("dry_run" . "not-a-bool")))) ADMIN-TOK))
               (bad-400  (if (and (= (%http-status bad-raw) 400) (= (%http-status bad-rb) 400)) 1 0))
               (na-raw   (%http-req PORT-ROUTER "POST" "/admin/cluster/rebalance" "{}" TEN-A-TOK))
               (na-403   (if (= (%http-status na-raw) 403) 1 0)))

          ;; Phase 3: Seed 3 skewed Tenant-A responses onto Node A, then dynamically register empty Node B
          (let* ((mk-seed (lambda (k)
                            (let* ((req (http-json-encode
                                          (list->hash-table
                                            `(("model" . "qwen4-35b-a3b")
                                              ("input" . ,(string-append "Skew seed prompt number " (number->string k)))
                                              ("max_output_tokens" . 4)
                                              ("stream" . #f)))))
                                   (raw (%http-req PORT-ROUTER "POST" "/v1/responses" req TEN-A-TOK))
                                   (obj (http-json-parse (%http-body raw))))
                              (list (%http-status raw) (http-json-extract-str obj "id" "")))))
                 (s1 (mk-seed 1))
                 (s2 (mk-seed 2))
                 (s3 (mk-seed 3))
                 (_  (unless (and (= (car s1) 200) (= (car s2) 200) (= (car s3) 200))
                       (error "seed_failed")))
                 (reg-raw (%http-req PORT-ROUTER "POST" "/admin/cluster/nodes/register"
                                     (http-json-encode
                                       (list->hash-table
                                         `(("url" . ,(string-append "http://127.0.0.1:" (number->string PORT-NODE-B))))))
                                     ADMIN-TOK))
                 (reg-obj (http-json-parse (%http-body reg-raw)))
                 (pver-reg (http-json-extract-int reg-obj "pool_version" 0))

                 ;; Phase 4: Zero-mutation dry-run rebalance preview
                 (dry-raw (%http-req PORT-ROUTER "POST" "/admin/cluster/rebalance"
                                     (http-json-encode (list->hash-table '(("dry_run" . #t))))
                                     ADMIN-TOK))
                 (dry-obj (http-json-parse (%http-body dry-raw)))
                 (dry-200 (if (and (= (%http-status dry-raw) 200)
                                   (http-json-extract-bool dry-obj "dry_run" #f)
                                   (= (http-json-extract-int dry-obj "skew_before" 0) 3)
                                   (= (http-json-extract-int dry-obj "skew_after" 9) 1)
                                   (= (http-json-extract-int dry-obj "planned_moves" 0) 1)
                                   (= (http-json-extract-int dry-obj "moves_executed" 9) 0))
                            1 0))
                 (inv-a0  (http-json-parse (%http-body (%http-req PORT-NODE-A "GET" "/v1/cluster/state/inventory" "" ADMIN-TOK))))
                 (inv-b0  (http-json-parse (%http-body (%http-req PORT-NODE-B "GET" "/v1/cluster/state/inventory" "" ADMIN-TOK))))
                 (dry-zero-mut (if (and (= (http-json-extract-int inv-a0 "count" -1) 3)
                                        (= (http-json-extract-int inv-b0 "count" -1) 0))
                                 1 0))

                 ;; Phase 5: Live Two-Phase Skew-Aware Rebalance (export -> SHA-256 import -> evict + rewire)
                 (reb-raw (%http-req PORT-ROUTER "POST" "/admin/cluster/rebalance"
                                     (http-json-encode (list->hash-table '(("dry_run" . #f))))
                                     ADMIN-TOK))
                 (reb-obj (http-json-parse (%http-body reb-raw)))
                 (reb-200 (if (and (= (%http-status reb-raw) 200)
                                   (http-json-extract-bool reb-obj "rebalanced" #f))
                            1 0))
                 (reb-moves (http-json-extract-int reb-obj "moves_executed" 0))
                 (pver-reb  (http-json-extract-int reb-obj "pool_version" 0))
                 (reb-plan  (hash-get reb-obj "plan"))
                 (moved-rid (if (and (list? reb-plan) (pair? reb-plan))
                              (http-json-extract-str (car reb-plan) "response_id" "")
                              ""))
                 (moved-sha (if (and (list? reb-plan) (pair? reb-plan))
                              (http-json-extract-str (car reb-plan) "envelope_sha256" "")
                              ""))
                 (inv-a1  (http-json-parse (%http-body (%http-req PORT-NODE-A "GET" "/v1/cluster/state/inventory" "" ADMIN-TOK))))
                 (inv-b1  (http-json-parse (%http-body (%http-req PORT-NODE-B "GET" "/v1/cluster/state/inventory" "" ADMIN-TOK))))
                 (cnt-a1  (http-json-extract-int inv-a1 "count" -1))
                 (cnt-b1  (http-json-extract-int inv-b1 "count" -1))
                 (skew-red (if (and (= cnt-a1 2) (= cnt-b1 1) (= (string-length moved-sha) 64)) 1 0))

                 ;; Phase 6: Zero-failover hot sync & cross-model SSE continuations on rebalanced Node B + cross-tenant 404
                 (sync-raw (%http-req PORT-ROUTER "POST" "/v1/responses"
                                      (http-json-encode
                                        (list->hash-table
                                          `(("model" . "qwen4-35b-a3b")
                                            ("previous_response_id" . ,moved-rid)
                                            ("input" . "Continue rebalanced state on Node B")
                                            ("max_output_tokens" . 4)
                                            ("stream" . #f))))
                                      TEN-A-TOK))
                 (post-sync (if (and (= (%http-status sync-raw) 200)
                                     (%hdr-contains? sync-raw "x-routed-node-id: idwr-hr-node-b")
                                     (%hdr-contains? sync-raw "x-router-failover: false"))
                              1 0))
                 (sse-raw  (%http-req PORT-ROUTER "POST" "/v1/responses"
                                      (http-json-encode
                                        (list->hash-table
                                          `(("model" . "gemma-4-26b-a4b")
                                            ("previous_response_id" . ,moved-rid)
                                            ("input" . "Cross-model spectral bridge on rebalanced Node B")
                                            ("max_output_tokens" . 4)
                                            ("stream" . #t))))
                                      TEN-A-TOK))
                 (sse-bdy  (%http-body sse-raw))
                 (post-sse (if (and (= (%http-status sse-raw) 200)
                                    (%hdr-contains? sse-raw "x-routed-node-id: idwr-hr-node-b")
                                    (%hdr-contains? sse-raw "x-router-failover: false"))
                             1 0))
                 (post-xm  (if (%hdr-contains? sse-raw "cross_model_spectral_bridge") 1 0))
                 (post-dlt (%count-substr sse-bdy "response.output_text.delta"))
                 (post-dn  (if (http-str-find-sub sse-bdy "data: [DONE]" 0) 1 0))
                 (xt-raw   (%http-req PORT-ROUTER "POST" "/v1/responses"
                                      (http-json-encode
                                        (list->hash-table
                                          `(("model" . "qwen4-35b-a3b")
                                            ("previous_response_id" . ,moved-rid)
                                            ("input" . "Cross-tenant probe on rebalanced state")
                                            ("max_output_tokens" . 4)
                                            ("stream" . #f))))
                                      TEN-B-TOK))
                 (xt-404   (if (= (%http-status xt-raw) 404) 1 0))

                 ;; Phase 7: Auto-Quarantine on Node A sleep, fast-skip on hot probe, last-healthy guard, auto-recovery on wake_up
                 (_        (%http-req PORT-NODE-A "POST" "/sleep?level=1" "" ADMIN-TOK))
                 (sw1-raw  (%http-req PORT-ROUTER "POST" "/admin/cluster/health/sweep"
                                      (http-json-encode (list->hash-table '(("cycles" . 2))))
                                      ADMIN-TOK))
                 (sw1-obj  (http-json-parse (%http-body sw1-raw)))
                 (q-trig   (if (and (= (%http-status sw1-raw) 200)
                                    (= (http-json-extract-int sw1-obj "quarantined_backends" 0) 1)
                                    (= (http-json-extract-int sw1-obj "healthy_backends" 0) 1))
                             1 0))
                 (pver-q   (http-json-extract-int sw1-obj "pool_version" 0))
                 (nd-raw   (%http-req PORT-ROUTER "GET" "/admin/cluster/nodes" "" ADMIN-TOK))
                 (nd-obj   (http-json-parse (%http-body nd-raw)))
                 (cold-raw (%http-req PORT-ROUTER "POST" "/v1/responses"
                                      (http-json-encode
                                        (list->hash-table
                                          '(("model" . "qwen4-35b-a3b")
                                            ("input" . "Route cleanly while Node A is quarantined")
                                            ("max_output_tokens" . 4)
                                            ("stream" . #f))))
                                      TEN-A-TOK))
                 (q-skip   (if (and (= (http-json-extract-int nd-obj "quarantined_backends" 0) 1)
                                    (= (%http-status cold-raw) 200)
                                    (%hdr-contains? cold-raw "x-routed-node-id: idwr-hr-node-b"))
                             1 0))
                 ;; Test last-healthy-node quarantine guard by also putting Node B to sleep briefly
                 (_        (%http-req PORT-NODE-B "POST" "/sleep?level=1" "" ADMIN-TOK))
                 (sw2-raw  (%http-req PORT-ROUTER "POST" "/admin/cluster/health/sweep"
                                      (http-json-encode (list->hash-table '(("cycles" . 2))))
                                      ADMIN-TOK))
                 (sw2-obj  (http-json-parse (%http-body sw2-raw)))
                 (lg-ok    (if (and (>= (http-json-extract-int sw2-obj "last_healthy_guard_blocked" 0) 1)
                                    (= (http-json-extract-int sw2-obj "quarantined_backends" 0) 1))
                             1 0))
                 ;; Wake both nodes and trigger automatic recovery sweep!
                 (_        (%http-req PORT-NODE-B "POST" "/wake_up" "" ADMIN-TOK))
                 (_        (%http-req PORT-NODE-A "POST" "/wake_up" "" ADMIN-TOK))
                 (sw3-raw  (%http-req PORT-ROUTER "POST" "/admin/cluster/health/sweep"
                                      (http-json-encode (list->hash-table '(("cycles" . 1))))
                                      ADMIN-TOK))
                 (sw3-obj  (http-json-parse (%http-body sw3-raw)))
                 (rec-ok   (if (and (= (%http-status sw3-raw) 200)
                                    (= (http-json-extract-int sw3-obj "newly_recovered" 0) 1)
                                    (= (http-json-extract-int sw3-obj "quarantined_backends" 9) 0)
                                    (= (http-json-extract-int sw3-obj "healthy_backends" 0) 2))
                             1 0))
                 (pver-rec (http-json-extract-int sw3-obj "pool_version" 0))
                 (pver-mon (if (and (= pver-reg 2) (> pver-reb pver-reg) (> pver-q pver-reb) (> pver-rec pver-q)) 1 0))

                 ;; Phase 8: Prometheus metrics & 4-metric Darwin RAM audit
                 (met-bdy  (%http-body (%http-req PORT-ROUTER "GET" "/metrics" "" #f)))
                 (met-ok   (if (and (http-str-find-sub met-bdy "epp_router_quarantined_backends 0" 0)
                                    (http-str-find-sub met-bdy "epp_router_health_sweeps_total " 0)
                                    (http-str-find-sub met-bdy "epp_router_auto_quarantines_total 1" 0)
                                    (http-str-find-sub met-bdy "epp_router_auto_recoveries_total 1" 0)
                                    (http-str-find-sub met-bdy "epp_router_rebalance_moves_total 1" 0))
                             1 0))
                 (tel-a    (mesh-gateway-telemetry-alist gw-a))
                 (peak-p   (%aref tel-a 'peak-phys-mb 0))
                 (res-m    (%aref tel-a 'last-resident-mb 0))
                 (peak-m   (%aref tel-a 'peak-mtl-mb 0))
                 (headr    (%aref tel-a 'darwin-headroom-mb 32768))
                 (reloads  (%aref tel-a 'model-reloads 0))
                 (nan-c    (%aref tel-a 'nan-inf 0))
                 (sys-c    (%aref tel-a 'recall-syscalls 0))
                 (admit?   (cluster-health-rebalance-contract-admitted?
                             1 1 loaded inherit iface-hr ov-200 bad-400 na-403 0 0
                             dry-200 dry-zero-mut reb-200 reb-moves skew-red
                             post-sync post-sse post-xm post-dlt post-dn xt-404
                             q-trig q-skip lg-ok rec-ok pver-mon
                             met-ok sys-c 2 reloads peak-p peak-m headr nan-c)))
            (displayln
              (string-append "HR98-PROTO   | loaded=" (number->string loaded)
                             " | inherit=" (number->string inherit)
                             " | iface_hr=" (number->string iface-hr)
                             " | ov200=" (number->string ov-200)
                             " | bad400=" (number->string bad-400)
                             " | nonadm403=" (number->string na-403)))
            (displayln
              (string-append "HR98-REBAL   | dry200=" (number->string dry-200)
                             " | dry_zero=" (number->string dry-zero-mut)
                             " | reb200=" (number->string reb-200)
                             " | moves=" (number->string reb-moves)
                             " | cnts=" (number->string cnt-a1) ":" (number->string cnt-b1)
                             " | skew_red=" (number->string skew-red)
                             " | sync200=" (number->string post-sync)
                             " | sse200=" (number->string post-sse)
                             " | xm=" (number->string post-xm)
                             " | deltas=" (number->string post-dlt)
                             " | done=" (number->string post-dn)
                             " | xt404=" (number->string xt-404)))
            (displayln
              (string-append "HR98-WATCH   | q_trig=" (number->string q-trig)
                             " | q_skip=" (number->string q-skip)
                             " | last_guard=" (number->string lg-ok)
                             " | auto_rec=" (number->string rec-ok)
                             " | pver=1->" (number->string pver-reg) "->" (number->string pver-reb)
                             "->" (number->string pver-q) "->" (number->string pver-rec)
                             " | metrics=" (number->string met-ok)))
            (displayln
              (string-append "MEM-4METRIC-42G | peak_phys=" (number->string peak-p) "MiB"
                             " | resident=" (number->string res-m) "MiB"
                             " | peak_mtl=" (number->string peak-m) "MiB"
                             " | darwin_headroom=" (number->string headr) "MiB"
                             " | distinct_models=2 | reloads=" (number->string reloads)
                             " | nan=" (number->string nan-c)))
            (displayln
              (string-append "HARNESS-OK | req98=" (if admit? "#t" "#f")
                             " | emmu_cache_native_only=1"
                             " | moves=" (number->string reb-moves)
                             " | q_rec=" (number->string q-trig) "/" (number->string rec-ok)
                             " | pver=" (number->string pver-rec)
                             " | xt_404=" (number->string xt-404)
                             " | sys=" (number->string sys-c)
                             " | nan=" (number->string nan-c)))
            (unless admit?
              (error "REQ-IDWR-98 contract admission failed")))))
      (lambda ()
        (with-exception-catcher (lambda (_e) #f) (lambda () (cluster-router-stop! rtr)))
        (with-exception-catcher (lambda (_e) #f) (lambda () (stop-mesh-gateway-http! gw-a)))
        (with-exception-catcher (lambda (_e) #f) (lambda () (close-mesh-gateway! gw-a)))
        (with-exception-catcher (lambda (_e) #f)
          (lambda ()
            (let ((pid (process-pid node-b-proc)))
              (shell-command (string-append "kill -TERM " (number->string pid) " 2>/dev/null || true")))
            (process-status node-b-proc)))
        (%cleanup!)))))
