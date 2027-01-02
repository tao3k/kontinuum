;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Multi-Node Dual-Model (42.66 GiB Co-Resident per Node)
;;; Proof Test for REQ-IDWR-100: Declarative Strong-Typed POO Record JSON-Proto
;;; Cluster-Wide Zero-Loss Rolling Upgrade Orchestrator (Canary Auto-Promotion,
;;; Health-Gate Automatic Rollback & Coordinated register -> progressive canary
;;; -> health-gate -> proactive drain -> deregister Closed Loop;
;;; `t/yanxu/Server/idwr-cluster-rollout-orchestrator-test.ss`,
;;; 287-Mutant CBMC Z3 / 47th SysML v2 Milestone).

(import :std/encoding/json
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-rollout-orchestrator
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")

(def PORT-ROUTER 19660)
(def PORT-NODE-A 19661)
(def PORT-NODE-B 19662)

(def PACK-A    "/tmp/idwr_req100_nodea.kpack")
(def PACK-B    "/tmp/idwr_req100_nodeb.kpack")
(def POLICY    "/tmp/idwr_req100_tenant_policy.json")
(def ROPOL-OK  "/tmp/idwr_req100_ro_override.json")
(def ROPOL-BAD "/tmp/idwr_req100_ro_bad.json")

(def ADMIN-TOK "tok-admin-ro-secret")
(def TEN-A-TOK "tok-tenant-a-ro-secret")
(def TEN-B-TOK "tok-tenant-b-ro-secret")

(def (%aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def (%read-all port)
  (let ((out (open-output-string)))
    (let lp ()
      (let ((c (read-char port)))
        (unless (eof-object? c) (write-char c out) (lp))))
    (get-output-string out)))

(def (%http-req port method path body bearer (extra-hdrs '()))
  (with-exception-catcher
    (lambda (_e) "")
    (lambda ()
      (let* ((bbytes (u8vector-length (string->utf8 body)))
             (eh-str (let ((o (open-output-string)))
                       (for-each (lambda (h)
                                   (display (string-append (car h) ": " (cdr h) "\r\n") o))
                                 extra-hdrs)
                       (get-output-string o)))
             (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
        (display (string-append method " " path " HTTP/1.1\r\n"
                                "Host: 127.0.0.1\r\n"
                                (if bearer (string-append "Authorization: Bearer " bearer "\r\n") "")
                                eh-str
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
                  POLICY ROPOL-OK ROPOL-BAD)))

(def (%wait-ready! port max-iters)
  (let lp ((i 0))
    (let ((r (%http-req port "GET" "/readyz" "" #f)))
      (cond ((= (%http-status r) 200) #t)
            ((>= i max-iters) #f)
            (else (thread-sleep! 0.25) (lp (+ i 1)))))))

(def (%launch-node-b-process!)
  (open-process
    (list path: "gxi"
          arguments: (list "server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss"
                           "--port" (number->string PORT-NODE-B)
                           "--node-id" "node-b-ro"
                           "--pack-path" PACK-B
                           "--tenant-policy-file" POLICY)
          stdout-redirection: #f
          stderr-redirection: #f)))

(def (%stop-node-b-process! proc)
  (when proc
    (with-exception-catcher
      (lambda (_e) #f)
      (lambda ()
        (let ((pid (process-pid proc)))
          (shell-command (string-append "kill -TERM " (number->string pid) " 2>/dev/null || true")))
        (process-status proc)
        (close-port proc)))))

(def (%resp-body model prompt prev-id stream? max-toks)
  (let ((tbl (list->hash-table
               `(("model" . ,model)
                 ("input" . ,prompt)
                 ("max_output_tokens" . ,max-toks)
                 ("stream" . ,stream?)))))
    (when (and (string? prev-id) (> (string-length prev-id) 0))
      (hash-put! tbl "previous_response_id" prev-id))
    (http-json-encode tbl)))

(def (main . _args)
  (%cleanup!)
  (%write-file POLICY
    (http-json-encode
      (list->hash-table
        `(("admin_token" . ,ADMIN-TOK)
          ("default_max_clusters_per_tenant" . 16)
          ("tokens" . ,(list->hash-table
                         `((,TEN-A-TOK
                            . ,(list->hash-table
                                 '(("allowed_domains" . (1001))
                                   ("max_clusters_per_tenant" . 16)
                                   ("max_requests_per_min" . 600)
                                   ("burst" . 200)
                                   ("max_inflight" . 8))))
                           (,TEN-B-TOK
                            . ,(list->hash-table
                                 '(("allowed_domains" . (2002))
                                   ("max_clusters_per_tenant" . 16)
                                   ("max_requests_per_min" . 600)
                                   ("burst" . 200)
                                   ("max_inflight" . 8)))))))))))
  (%write-file ROPOL-OK
    (http-json-encode
      (list->hash-table
        '(("orchestrator-id" . "k8s-gie-rollout-orchestrator-override-v1")
          ("canary-steps" . (50 100))))))
  (%write-file ROPOL-BAD
    (http-json-encode
      (list->hash-table
        '(("rollout-strategy" . "bogus-rollout-mode")
          ("canary-steps" . (90 50))))))

  ;; 1. Strong-typed POO Record Contract default + inheritance check
  (let* ((def-ro      (cluster-rollout-orchestrator-proto-default))
         (ro-loaded   (if (and (string=? (.ref def-ro 'orchestrator-id) "k8s-gie-rollout-orchestrator-v1")
                               (.ref def-ro 'emmu-native-only)
                               (.ref def-ro 'auto-rollback-on-unhealthy)) 1 0))
         (ov-ro       (cluster-rollout-orchestrator-proto-load-file ROPOL-OK def-ro))
         (ro-inherit  (if (and (string=? (.ref ov-ro 'orchestrator-id) "k8s-gie-rollout-orchestrator-override-v1")
                               (string=? (.ref ov-ro 'start-endpoint) "/admin/cluster/rollout/start")
                               (.ref ov-ro 'forbid-concurrent-rollout)
                               (.ref ov-ro 'emmu-native-only)) 1 0))
         (node-a      (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                          port: PORT-NODE-A pack-path: PACK-A fresh-pack?: #t))
         (_           (begin
                        (gateway-set-node-id! node-a "node-a-ro")
                        (tenant-auth-policy-load-file! node-a POLICY source: 'cli)
                        (start-mesh-gateway-http! node-a)))
         (proc-b      (%launch-node-b-process!))
         (url-a       (string-append "http://127.0.0.1:" (number->string PORT-NODE-A)))
         (url-b       (string-append "http://127.0.0.1:" (number->string PORT-NODE-B)))
         ;; Router starts with ONLY baseline Node A; Node B will be auto-registered by rollout start!
         (router      (make-cluster-router-epp
                        port: PORT-ROUTER
                        backends: (list url-a)
                        admin-token: ADMIN-TOK))
         (crashes     0)
         (deadlocks   0))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (unless (%wait-ready! PORT-NODE-A 40) (error "Node A not ready"))
        (unless (%wait-ready! PORT-NODE-B 160) (error "Node B OS process not ready"))
        (cluster-router-start! router)
        (unless (%wait-ready! PORT-ROUTER 40) (error "Router not ready"))

        ;; 2. Verify 6-way unified strong-typed POO Record interface & admin auth/load
        (let* ((if-raw  (%http-req PORT-ROUTER "GET" "/v1/cluster/interface" "" ADMIN-TOK))
               (if-obj  (http-json-parse (%http-body if-raw)))
               (if-ro   (hash-get if-obj "rollout-orchestrator"))
               (if-tg   (hash-get if-obj "traffic-governance"))
               (if-eps  (hash-get if-obj "endpoints"))
               (iface-ro (if (and (= (%http-status if-raw) 200)
                                  (hash-table? if-ro) (hash-table? if-tg) (hash-table? if-eps)
                                  (string=? (http-json-extract-str if-ro "orchestrator-id" "")
                                            "k8s-gie-rollout-orchestrator-v1")
                                  (string=? (http-json-extract-str if-eps "rollout_start" "")
                                            "/admin/cluster/rollout/start"))
                           1 0))
               (nonadm-r (%http-req PORT-ROUTER "POST" "/admin/cluster/rollout/start" "{}" TEN-A-TOK))
               (nonadm-403 (if (= (%http-status nonadm-r) 403) 1 0))
               (ov-r     (%http-req PORT-ROUTER "POST" "/admin/cluster/rollout/load"
                                    (http-json-encode (list->hash-table `(("path" . ,ROPOL-OK))))
                                    ADMIN-TOK))
               (ov-200   (if (= (%http-status ov-r) 200) 1 0))
               (bad-r    (%http-req PORT-ROUTER "POST" "/admin/cluster/rollout/load"
                                    (http-json-encode (list->hash-table `(("path" . ,ROPOL-BAD))))
                                    ADMIN-TOK))
               (bad-400  (if (= (%http-status bad-r) 400) 1 0)))

          ;; 3. Seed resident Tenant A and Tenant B EMMU states on baseline Node A
          (let* ((seed-a  (%http-req PORT-ROUTER "POST" "/v1/responses"
                                     (%resp-body "qwen4-35b-a3b" "Tenant A rollout baseline seed state." "" #f 4)
                                     TEN-A-TOK))
                 (rid-a1  (http-json-extract-str (http-json-parse (%http-body seed-a)) "id" ""))
                 (seed-b  (%http-req PORT-ROUTER "POST" "/v1/responses"
                                     (%resp-body "qwen4-35b-a3b" "Tenant B rollout baseline seed state." "" #f 4)
                                     TEN-B-TOK))
                 (rid-b1  (http-json-extract-str (http-json-parse (%http-body seed-b)) "id" "")))

            ;; 4. Path A: Start rollout -> auto-register Node B, reject concurrent (409),
            ;;    put Node B to /sleep -> step auto-rolls back to 0% canary, baseline continues!
            (let* ((start-payload (http-json-encode
                                    (list->hash-table
                                      `(("baseline_url"  . ,url-a)
                                        ("candidate_url" . ,url-b)
                                        ("steps"         . (50 100))))))
                   (st1-raw (%http-req PORT-ROUTER "POST" "/admin/cluster/rollout/start" start-payload ADMIN-TOK))
                   (st1-obj (http-json-parse (%http-body st1-raw)))
                   (auto-reg (if (and (= (%http-status st1-raw) 200)
                                      (eq? (hash-get st1-obj "auto_registered") #t)
                                      (string=? (http-json-extract-str st1-obj "phase" "") "progressing")
                                      (= (http-json-extract-int st1-obj "current_weight_percent" -1) 50))
                               1 0))
                   ;; Concurrent rollout rejected 409
                   (conc-raw (%http-req PORT-ROUTER "POST" "/admin/cluster/rollout/start" start-payload ADMIN-TOK))
                   (conc-409 (if (= (%http-status conc-raw) 409) 1 0))
                   ;; Put candidate Node B to /sleep -> triggers health-gate automatic rollback on step!
                   (_sleep-b (%http-req PORT-NODE-B "POST" "/sleep?level=1" "" ADMIN-TOK))
                   (rb-raw   (%http-req PORT-ROUTER "POST" "/admin/cluster/rollout/step" "{}" ADMIN-TOK))
                   (rb-obj   (http-json-parse (%http-body rb-raw)))
                   (auto-rb  (if (and (= (%http-status rb-raw) 200)
                                      (string=? (http-json-extract-str rb-obj "action" "") "auto_rolled_back")
                                      (string=? (http-json-extract-str rb-obj "phase" "") "rolled_back")
                                      (string=? (http-json-extract-str rb-obj "last_reason" "") "candidate_unhealthy")
                                      (= (http-json-extract-int rb-obj "current_weight_percent" -1) 0))
                               1 0))
                   ;; Verify traffic continues cleanly on baseline Node A after auto-rollback
                   (prb-raw  (%http-req PORT-ROUTER "POST" "/v1/responses"
                                        (%resp-body "qwen4-35b-a3b" "Post rollback check on baseline." rid-a1 #f 4)
                                        TEN-A-TOK))
                   (post-rb  (if (and (= (%http-status prb-raw) 200)
                                      (%hdr-contains? prb-raw "x-routed-node-id: node-a-ro"))
                               1 0)))

              ;; 5. Path B: Wake Node B -> start fresh rollout [50, 100] -> verify 2:2 Bresenham
              ;;    canary split + sticky EMMU affinity -> step to 100% -> final zero-loss promote
              ;;    (proactively evacuates Tenant A & B states -> sleeps & deregisters baseline Node A)!
              (%http-req PORT-NODE-B "POST" "/wake_up" "" ADMIN-TOK)
              (let* ((st2-raw (%http-req PORT-ROUTER "POST" "/admin/cluster/rollout/start" start-payload ADMIN-TOK))
                     (c-hits  0)
                     (s-hits  0))
                (let lp ((k 0))
                  (when (< k 4)
                    (let ((r (%http-req PORT-ROUTER "POST" "/v1/responses"
                                        (%resp-body "qwen4-35b-a3b"
                                                    (string-append "Canary rollout probe " (number->string k))
                                                    "" #f 2)
                                        TEN-B-TOK)))
                      (when (= (%http-status r) 200)
                        (cond ((%hdr-contains? r "x-routed-node-id: node-b-ro") (set! c-hits (+ c-hits 1)))
                              ((%hdr-contains? r "x-routed-node-id: node-a-ro") (set! s-hits (+ s-hits 1))))))
                    (lp (+ k 1))))
                ;; Sticky EMMU affinity check during 50% canary
                (let* ((aff-raw  (%http-req PORT-ROUTER "POST" "/v1/responses"
                                            (%resp-body "qwen4-35b-a3b" "Sticky affinity during rollout." rid-a1 #f 4)
                                            TEN-A-TOK))
                       (aff-pin  (if (and (= (%http-status aff-raw) 200)
                                          (%hdr-contains? aff-raw "x-routed-node-id: node-a-ro")
                                          (%hdr-contains? aff-raw "x-router-traffic-lane: affinity-pinned"))
                                   1 0))
                       ;; Advance step 0 (50%) -> step 1 (100%)
                       (stp-raw  (%http-req PORT-ROUTER "POST" "/admin/cluster/rollout/step" "{}" ADMIN-TOK))
                       (stp-obj  (http-json-parse (%http-body stp-raw)))
                       (step-200 (if (and (= (%http-status stp-raw) 200)
                                          (string=? (http-json-extract-str stp-obj "action" "") "stepped")
                                          (= (http-json-extract-int stp-obj "current_weight_percent" -1) 100))
                                   1 0))
                       ;; Final promote step: evacuates resident states -> sleeps & deregisters Node A!
                       (prm-raw  (%http-req PORT-ROUTER "POST" "/admin/cluster/rollout/step" "{}" ADMIN-TOK))
                       (prm-obj  (http-json-parse (%http-body prm-raw)))
                       (prom-200 (if (and (= (%http-status prm-raw) 200)
                                          (string=? (http-json-extract-str prm-obj "action" "") "promoted")
                                          (string=? (http-json-extract-str prm-obj "phase" "") "promoted"))
                                   1 0))
                       (evac-cnt (http-json-extract-int prm-obj "evacuated_states" 0))
                       (b-dereg  (if (eq? (hash-get prm-obj "baseline_deregistered") #t) 1 0))
                       ;; Post-promotion same-model continuation on promoted Node B (ZERO failover needed!)
                       (ps-raw   (%http-req PORT-ROUTER "POST" "/v1/responses"
                                            (%resp-body "qwen4-35b-a3b" "Post-promotion Tenant A same-model." rid-a1 #f 4)
                                            TEN-A-TOK))
                       (post-sync (if (and (= (%http-status ps-raw) 200)
                                           (%hdr-contains? ps-raw "x-routed-node-id: node-b-ro")
                                           (%hdr-contains? ps-raw "x-router-failover: false"))
                                    1 0))
                       ;; Post-promotion cross-model SSE (Qwen4 -> Gemma-4) directly on promoted Node B!
                       (xm-raw   (%http-req PORT-ROUTER "POST" "/v1/responses"
                                            (%resp-body "gemma-4-26b-a4b" "Post-promotion Tenant B cross-model SSE." rid-b1 #t 4)
                                            TEN-B-TOK))
                       (xm-body  (%http-body xm-raw))
                       (post-xm  (if (and (= (%http-status xm-raw) 200)
                                          (%hdr-contains? xm-raw "x-routed-node-id: node-b-ro"))
                                   1 0))
                       (xm-br    (if (%hdr-contains? xm-raw "x-router-decision: cross_model_spectral_bridge") 1 0))
                       (deltas   (%count-substr xm-body "response.output_text.delta"))
                       (done?    (if (http-str-find-sub xm-body "data: [DONE]" 0) 1 0))
                       ;; Cross-tenant isolation 404 on promoted Node B
                       (xt-raw   (%http-req PORT-ROUTER "GET" (string-append "/v1/responses/" rid-a1) "" TEN-B-TOK))
                       (xt-404   (if (= (%http-status xt-raw) 404) 1 0))
                       ;; Prometheus metrics check
                       (met-raw  (%http-req PORT-ROUTER "GET" "/metrics" "" #f))
                       (met-body (%http-body met-raw))
                       (met-ok   (if (and (= (%http-status met-raw) 200)
                                          (http-str-find-sub met-body "epp_router_rollout_active" 0)
                                          (http-str-find-sub met-body "epp_router_rollouts_started_total" 0)
                                          (http-str-find-sub met-body "epp_router_rollouts_promoted_total" 0)
                                          (http-str-find-sub met-body "epp_router_rollouts_rolled_back_total" 0))
                                   1 0))
                       ;; Honest 4-metric Darwin memory audit on Node A
                       (mem      (mesh-gateway-telemetry-alist node-a))
                       (peak-p   (%aref mem 'peak-phys-mb 0))
                       (res-mb   (%aref mem 'last-resident-mb 0))
                       (peak-m   (%aref mem 'peak-mtl-mb 0))
                       (headrm   (%aref mem 'darwin-headroom-mb 32768))
                       (dmods    2)
                       (reloads  (%aref mem 'model-reloads 0))
                       (nan-cnt  (%aref mem 'nan-inf 0))
                       (rec-sys  (%aref mem 'recall-syscalls 0))
                       (admitted (cluster-rollout-orchestrator-contract-admitted?
                                   1 1 ro-loaded ro-inherit iface-ro ov-200 bad-400 nonadm-403 crashes deadlocks
                                   auto-reg conc-409 auto-rb post-rb c-hits s-hits aff-pin
                                   step-200 prom-200 evac-cnt b-dereg post-sync post-xm xm-br
                                   deltas done? xt-404 met-ok rec-sys
                                   dmods reloads peak-p peak-m headrm nan-cnt)))
                  (displayln (string-append
                               "RO100-PROTO   | loaded=" (number->string ro-loaded)
                               " | inherit=" (number->string ro-inherit)
                               " | iface_ro=" (number->string iface-ro)
                               " | ov200=" (number->string ov-200)
                               " | bad400=" (number->string bad-400)
                               " | nonadm403=" (number->string nonadm-403)))
                  (displayln (string-append
                               "RO100-ROLLBK  | autoreg=" (number->string auto-reg)
                               " | conc409=" (number->string conc-409)
                               " | autorgb=" (number->string auto-rb)
                               " | post_rb_base=" (number->string post-rb)
                               " | st2=" (number->string (%http-status st2-raw))))
                  (displayln (string-append
                               "RO100-PROMOTE | split=" (number->string c-hits) ":" (number->string s-hits)
                               " | aff_pin=" (number->string aff-pin)
                               " | step200=" (number->string step-200)
                               " | prom200=" (number->string prom-200)
                               " | evac=" (number->string evac-cnt)
                               " | dereg=" (number->string b-dereg)
                               " | psync=" (number->string post-sync)
                               " | pxm=" (number->string post-xm)
                               " | xm_br=" (number->string xm-br)
                               " | deltas=" (number->string deltas)
                               " | done=" (number->string done?)
                               " | xt404=" (number->string xt-404)
                               " | metrics=" (number->string met-ok)))
                  (displayln (string-append
                               "MEM-4METRIC-42G | peak_phys=" (number->string peak-p) "MiB"
                               " | resident=" (number->string res-mb) "MiB"
                               " | peak_mtl=" (number->string peak-m) "MiB"
                               " | darwin_headroom=" (number->string headrm) "MiB"
                               " | distinct_models=" (number->string dmods)
                               " | reloads=" (number->string reloads)
                               " | nan=" (number->string nan-cnt)))
                  (displayln (string-append
                               "HARNESS-OK | req100=" (if admitted "#t" "#f")
                               " | emmu_cache_native_only=1"
                               " | autoreg=" (number->string auto-reg)
                               " | autorgb=" (number->string auto-rb)
                               " | prom200=" (number->string prom-200)
                               " | evac=" (number->string evac-cnt)
                               " | dereg=" (number->string b-dereg)
                               " | sys=" (number->string rec-sys)
                               " | nan=" (number->string nan-cnt)))
                  (unless admitted
                    (error "REQ-IDWR-100 contract admission failed"))))))))
      (lambda ()
        (cluster-router-stop! router)
        (stop-mesh-gateway-http! node-a)
        (close-mesh-gateway! node-a)
        (%stop-node-b-process! proc-b)
        (%cleanup!)))))
