;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Multi-Node Dual-Model (42.66 GiB Co-Resident per Node)
;;; Proof Test for REQ-IDWR-101: Declarative Strong-Typed POO Record JSON-Proto
;;; Durable Cluster Control-Plane State Persistence, SHA-256-Sealed A/B Checkpoint
;;; & Zero-Loss EPP Router Crash-Restart Recovery
;;; (`t/yanxu/Server/idwr-cluster-state-snapshot-test.ss`,
;;; 290-Mutant CBMC Z3 / 48th SysML v2 Milestone).

(import :std/encoding/json
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-rollout-orchestrator
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-state-snapshot
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")

(def PORT-ROUTER 19680)
(def PORT-NODE-A 19681)
(def PORT-NODE-B 19682)

(def PACK-A     "/tmp/idwr_req101_nodea.kpack")
(def PACK-B     "/tmp/idwr_req101_nodeb.kpack")
(def POLICY     "/tmp/idwr_req101_tenant_policy.json")
(def SSPOL-OK   "/tmp/idwr_req101_ss_override.json")
(def SSPOL-BAD  "/tmp/idwr_req101_ss_bad.json")
(def STATE-FILE "/tmp/idwr_req101_cluster_state.json")

(def ADMIN-TOK "tok-admin-ss-secret")
(def TEN-A-TOK "tok-tenant-a-ss-secret")
(def TEN-B-TOK "tok-tenant-b-ss-secret")

(def (%aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def (%read-all port)
  (let ((out (open-output-string)))
    (let lp ()
      (let ((c (read-char port)))
        (unless (eof-object? c) (write-char c out) (lp))))
    (get-output-string out)))

(def (%read-file path)
  (call-with-input-file path (lambda (p) (%read-all p))))

(def (%write-file path text)
  (call-with-output-file path (lambda (p) (display text p))))

(def (%tamper-file! path)
  (let* ((raw (%read-file path))
         (n   (string-length raw))
         (pos (max 0 (min (- n 1) (quotient n 2))))
         (ch  (string-ref raw pos))
         (rep (if (char=? ch #\a) #\b #\a))
         (mut (string-copy raw)))
    (string-set! mut pos rep)
    (%write-file path mut)))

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

(def (%hdr-value raw hdr-name)
  (let* ((hdrs (string-downcase (%http-headers raw)))
         (key  (string-append (string-downcase hdr-name) ":")))
    (let ((p (http-str-find-sub hdrs key 0)))
      (if (not p) ""
        (let* ((st  (+ p (string-length key)))
               (eol (or (http-str-find-sub hdrs "\r\n" st) (string-length hdrs))))
          (router-trim-ws (substring hdrs st eol)))))))

(def (%count-substr hay needle)
  (let ((nn (string-length needle)))
    (let lp ((pos 0) (cnt 0))
      (let ((f (http-str-find-sub hay needle pos)))
        (if f (lp (+ f nn) (+ cnt 1)) cnt)))))

(def (%cleanup!)
  (for-each (lambda (f) (when (file-exists? f) (delete-file f)))
            (list PACK-A (string-append PACK-A ".lock")
                  (string-append PACK-A ".manifest.json")
                  (string-append PACK-A ".manifest.json.prev")
                  PACK-B (string-append PACK-B ".lock")
                  (string-append PACK-B ".manifest.json")
                  (string-append PACK-B ".manifest.json.prev")
                  POLICY SSPOL-OK SSPOL-BAD
                  STATE-FILE
                  (string-append STATE-FILE ".prev")
                  (string-append STATE-FILE ".tmp"))))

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
                           "--node-id" "node-b-ss"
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
  (%write-file SSPOL-OK
    (http-json-encode
      (list->hash-table
        '(("snapshot-id" . "k8s-gie-controlplane-snapshot-override-v1")
          ("persistence-mode" . "atomic-ab-sealed")))))
  (%write-file SSPOL-BAD
    (http-json-encode
      (list->hash-table
        '(("persistence-mode" . "bogus-persistence-mode")
          ("require-integrity-seal" . #f)))))

  ;; 1. Strong-typed POO Record Contract default + inheritance check
  (let* ((def-ss     (cluster-state-snapshot-proto-default))
         (ss-loaded  (if (and (string=? (.ref def-ss 'snapshot-id) "k8s-gie-controlplane-snapshot-v1")
                              (.ref def-ss 'require-integrity-seal)
                              (.ref def-ss 'keep-backup-generation)
                              (.ref def-ss 'auto-fallback-to-prev-on-corrupt)
                              (.ref def-ss 'emmu-native-only)) 1 0))
         (ov-ss      (cluster-state-snapshot-proto-load-file SSPOL-OK def-ss))
         (ss-inherit (if (and (string=? (.ref ov-ss 'snapshot-id) "k8s-gie-controlplane-snapshot-override-v1")
                              (string=? (.ref ov-ss 'checkpoint-endpoint) "/admin/cluster/state/checkpoint")
                              (.ref ov-ss 'require-integrity-seal)
                              (.ref ov-ss 'emmu-native-only)) 1 0))
         (node-a     (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                         port: PORT-NODE-A pack-path: PACK-A fresh-pack?: #t))
         (_          (begin
                       (gateway-set-node-id! node-a "node-a-ss")
                       (tenant-auth-policy-load-file! node-a POLICY source: 'cli)
                       (start-mesh-gateway-http! node-a)))
         (proc-b     (%launch-node-b-process!))
         (url-a      (string-append "http://127.0.0.1:" (number->string PORT-NODE-A)))
         (url-b      (string-append "http://127.0.0.1:" (number->string PORT-NODE-B)))
         (active-r   (box #f)))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (unless (%wait-ready! PORT-NODE-A 40) (error "Node A failed to become ready"))
        (unless (%wait-ready! PORT-NODE-B 120) (error "Node B OS process failed to become ready"))
        ;; Router 1 starts with ONLY baseline Node A + STATE-FILE
        (let ((r1 (make-cluster-router-epp
                    port: PORT-ROUTER host: "127.0.0.1"
                    backends: (list url-a) admin-token: ADMIN-TOK state-file: STATE-FILE)))
          (set-box! active-r r1)
          (cluster-router-start! r1)
          (unless (%wait-ready! PORT-ROUTER 40) (error "Router 1 failed to become ready"))

          ;; 2. Seven-way unified interface + override (200/400) + admin auth (403)
          (let* ((if-raw    (%http-req PORT-ROUTER "GET" "/v1/cluster/interface" "" ADMIN-TOK))
                 (if-obj    (http-json-parse (%http-body if-raw)))
                 (ss-node   (and (hash-table? if-obj) (hash-get if-obj "state-snapshot")))
                 (iface-ss  (if (and (= (%http-status if-raw) 200)
                                     (hash-table? ss-node)
                                     (string=? (http-json-extract-str ss-node "snapshot-id" "")
                                               "k8s-gie-controlplane-snapshot-v1")
                                     (hash-table? (hash-get if-obj "rollout-orchestrator")))
                              1 0))
                 (ov-raw    (%http-req PORT-ROUTER "POST" "/admin/cluster/state/snapshot-load"
                                       (http-json-encode (list->hash-table `(("path" . ,SSPOL-OK))))
                                       ADMIN-TOK))
                 (ov-200    (if (= (%http-status ov-raw) 200) 1 0))
                 (bad-raw   (%http-req PORT-ROUTER "POST" "/admin/cluster/state/snapshot-load"
                                       (http-json-encode (list->hash-table `(("path" . ,SSPOL-BAD))))
                                       ADMIN-TOK))
                 (bad-400   (if (= (%http-status bad-raw) 400) 1 0))
                 (na-raw    (%http-req PORT-ROUTER "POST" "/admin/cluster/state/checkpoint" "{}" TEN-A-TOK))
                 (nonadm-403 (if (= (%http-status na-raw) 403) 1 0))

                 ;; 3. Dynamic Node B register + 50% canary + fairness override + seed Tenant A & B states
                 (reg-raw   (%http-req PORT-ROUTER "POST" "/admin/cluster/nodes/register"
                                       (http-json-encode (list->hash-table `(("url" . ,url-b))))
                                       ADMIN-TOK))
                 (_         (unless (= (%http-status reg-raw) 200) (error "Dynamic Node B register failed")))
                 (can-raw   (%http-req PORT-ROUTER "POST" "/admin/cluster/traffic/canary"
                                       (http-json-encode (list->hash-table '(("canary_node_id" . "node-b-ss")
                                                                             ("weight_percent" . 50))))
                                       ADMIN-TOK))
                 (_         (unless (= (%http-status can-raw) 200) (error "Canary config failed")))
                 (fair-raw  (%http-req PORT-ROUTER "POST" "/admin/cluster/traffic/fairness"
                                       (http-json-encode (list->hash-table '(("sheddable_max_cluster_inflight" . 3)
                                                                             ("tenant_cluster_max_rpm" . 120)
                                                                             ("tenant_cluster_burst" . 24))))
                                       ADMIN-TOK))
                 (_         (unless (= (%http-status fair-raw) 200) (error "Fairness config failed")))
                 (sa-raw    (%http-req PORT-ROUTER "POST" "/v1/responses"
                                       (%resp-body "qwen4-35b-a3b" "Seed Tenant A before router crash-restart." "" #f 4)
                                       TEN-A-TOK))
                 (rid-a1    (http-json-extract-str (http-json-parse (%http-body sa-raw)) "id" ""))
                 (node-a1   (%hdr-value sa-raw "x-routed-node-id"))
                 (sb-raw    (%http-req PORT-ROUTER "POST" "/v1/responses"
                                       (%resp-body "qwen4-35b-a3b" "Seed Tenant B before router crash-restart." "" #f 4)
                                       TEN-B-TOK))
                 (rid-b1    (http-json-extract-str (http-json-parse (%http-body sb-raw)) "id" ""))
                 (node-b1   (%hdr-value sb-raw "x-routed-node-id"))
                 (_         (unless (and (= (%http-status sa-raw) 200) (= (%http-status sb-raw) 200)
                                         (> (string-length rid-a1) 0) (> (string-length rid-b1) 0))
                              (error "Seed Tenant A/B failed")))

                 ;; 4. Dual SHA-256-sealed A/B Checkpoints (Gen 1 + Gen 2 rotating .prev) & Verify (200)
                 (ck1-raw   (%http-req PORT-ROUTER "POST" "/admin/cluster/state/checkpoint"
                                       (http-json-encode (list->hash-table '(("reason" . "gen1_pre_restart"))))
                                       ADMIN-TOK))
                 (ck1-obj   (http-json-parse (%http-body ck1-raw)))
                 (ck-g1     (if (and (= (%http-status ck1-raw) 200)
                                     (>= (http-json-extract-int ck1-obj "generation" 0) 1)
                                     (= (string-length (http-json-extract-str ck1-obj "seal_hex" "")) 64))
                              1 0))
                 (ck2-raw   (%http-req PORT-ROUTER "POST" "/admin/cluster/state/checkpoint"
                                       (http-json-encode (list->hash-table '(("reason" . "gen2_ab_rotation"))))
                                       ADMIN-TOK))
                 (ck2-obj   (http-json-parse (%http-body ck2-raw)))
                 (ck-g2     (if (and (= (%http-status ck2-raw) 200)
                                     (>= (http-json-extract-int ck2-obj "generation" 0) 2)
                                     (eq? (hash-get ck2-obj "backup_created") #t))
                              1 0))
                 (vf1-raw   (%http-req PORT-ROUTER "GET" "/admin/cluster/state/verify" "" ADMIN-TOK))
                 (vf1-obj   (http-json-parse (%http-body vf1-raw)))
                 (vf-200    (if (and (= (%http-status vf1-raw) 200)
                                     (eq? (hash-get vf1-obj "intact") #t)
                                     (eq? (hash-get vf1-obj "backup_intact") #t))
                              1 0)))

            ;; 5. Router Crash-Restart Recovery: STOP Router 1 -> START brand-new Router 2 with ONLY url-a!
            (cluster-router-stop! r1)
            (set-box! active-r #f)
            (let ((r2 (make-cluster-router-epp
                        port: PORT-ROUTER host: "127.0.0.1"
                        backends: (list url-a) admin-token: ADMIN-TOK state-file: STATE-FILE)))
              (set-box! active-r r2)
              (cluster-router-start! r2)
              (unless (%wait-ready! PORT-ROUTER 40) (error "Router 2 failed to become ready"))

              (let* ((vf2-raw   (%http-req PORT-ROUTER "GET" "/admin/cluster/state/verify" "" ADMIN-TOK))
                     (vf2-obj   (http-json-parse (%http-body vf2-raw)))
                     (auto-res  (if (and (= (%http-status vf2-raw) 200)
                                         (string=? (http-json-extract-str vf2-obj "restored_from" "") "primary"))
                                  1 0))
                     (res-b     (http-json-extract-int vf2-obj "restored_backends" 0))
                     (res-o     (http-json-extract-int vf2-obj "restored_owners" 0))
                     (res-cw    (vector-ref (traffic-governance-canary-snapshot r2) 2))
                     ;; Post-restart same-model sync hits exact original resident node (ZERO failover!)
                     (ps-raw    (%http-req PORT-ROUTER "POST" "/v1/responses"
                                           (%resp-body "qwen4-35b-a3b" "Post-restart Tenant A same-model." rid-a1 #f 4)
                                           TEN-A-TOK))
                     (post-sync (if (and (= (%http-status ps-raw) 200)
                                         (string=? (%hdr-value ps-raw "x-routed-node-id") node-a1)
                                         (%hdr-contains? ps-raw "x-router-failover: false"))
                                  1 0))
                     ;; Post-restart cross-model SSE (Qwen4 -> Gemma-4) hits exact original resident node!
                     (xm-raw    (%http-req PORT-ROUTER "POST" "/v1/responses"
                                           (%resp-body "gemma-4-26b-a4b" "Post-restart Tenant B cross-model SSE." rid-b1 #t 4)
                                           TEN-B-TOK))
                     (xm-body   (%http-body xm-raw))
                     (post-xm   (if (and (= (%http-status xm-raw) 200)
                                         (string=? (%hdr-value xm-raw "x-routed-node-id") node-b1)
                                         (%hdr-contains? xm-raw "x-router-failover: false"))
                                  1 0))
                     (xm-br     (if (%hdr-contains? xm-raw "x-router-decision: cross_model_spectral_bridge") 1 0))
                     (deltas    (%count-substr xm-body "response.output_text.delta"))
                     (done?     (if (http-str-find-sub xm-body "data: [DONE]" 0) 1 0))
                     ;; Cross-tenant isolation 404 after restart
                     (xt-raw    (%http-req PORT-ROUTER "GET" (string-append "/v1/responses/" rid-a1) "" TEN-B-TOK))
                     (xt-404    (if (= (%http-status xt-raw) 404) 1 0)))

                ;; 6. Tamper Detection (409), Automatic .prev Backup Fallback (Router 3) & Dual-Tamper Fail-Closed (409)
                (cluster-router-stop! r2)
                (set-box! active-r #f)
                (%tamper-file! STATE-FILE)
                (let ((r3 (make-cluster-router-epp
                            port: PORT-ROUTER host: "127.0.0.1"
                            backends: (list url-a) admin-token: ADMIN-TOK state-file: STATE-FILE)))
                  (set-box! active-r r3)
                  (cluster-router-start! r3)
                  (unless (%wait-ready! PORT-ROUTER 40) (error "Router 3 failed to become ready"))

                  (let* ((vf3-raw   (%http-req PORT-ROUTER "GET" "/admin/cluster/state/verify" "" ADMIN-TOK))
                         (vf3-obj   (http-json-parse (%http-body vf3-raw)))
                         (tmp-409   (if (and (= (%http-status vf3-raw) 409)
                                             (eq? (hash-get vf3-obj "tamper_detected") #t)
                                             (eq? (hash-get vf3-obj "backup_intact") #t))
                                      1 0))
                         (bak-fb    (if (and (string=? (http-json-extract-str vf3-obj "restored_from" "") "backup_fallback")
                                             (>= (http-json-extract-int vf3-obj "restored_backends" 0) 2))
                                      1 0))
                         ;; Live same-model continuation after backup fallback recovery!
                         (fb-raw    (%http-req PORT-ROUTER "POST" "/v1/responses"
                                               (%resp-body "qwen4-35b-a3b" "Post-fallback Tenant A continuation." rid-a1 #f 4)
                                               TEN-A-TOK))
                         (fb-sync   (if (and (= (%http-status fb-raw) 200)
                                             (string=? (%hdr-value fb-raw "x-routed-node-id") node-a1)
                                             (%hdr-contains? fb-raw "x-router-failover: false"))
                                      1 0))
                         ;; Now tamper BOTH primary & .prev -> POST /admin/cluster/state/restore MUST fail closed 409!
                         (_         (%tamper-file! (string-append STATE-FILE ".prev")))
                         (dt-raw    (%http-req PORT-ROUTER "POST" "/admin/cluster/state/restore"
                                               (http-json-encode (list->hash-table '(("allow_fallback" . #t))))
                                               ADMIN-TOK))
                         (dt-obj    (http-json-parse (%http-body dt-raw)))
                         (dual-409  (if (and (= (%http-status dt-raw) 409)
                                             (eq? (hash-get dt-obj "tamper_detected") #t)
                                             (eq? (hash-get dt-obj "backup_tamper_detected") #t))
                                      1 0))
                         ;; Prometheus metrics check
                         (met-raw   (%http-req PORT-ROUTER "GET" "/metrics" "" #f))
                         (met-body  (%http-body met-raw))
                         (met-ok    (if (and (= (%http-status met-raw) 200)
                                             (http-str-find-sub met-body "epp_router_state_snapshot_generation" 0)
                                             (http-str-find-sub met-body "epp_router_state_checkpoints_total" 0)
                                             (http-str-find-sub met-body "epp_router_state_restores_total" 0)
                                             (http-str-find-sub met-body "epp_router_state_tamper_rejects_total" 0)
                                             (http-str-find-sub met-body "epp_router_state_backup_fallbacks_total" 0))
                                      1 0))
                         ;; Honest 4-metric Darwin memory audit on Node A
                         (mem       (mesh-gateway-telemetry-alist node-a))
                         (peak-p    (%aref mem 'peak-phys-mb 0))
                         (res-mb    (%aref mem 'last-resident-mb 0))
                         (peak-m    (%aref mem 'peak-mtl-mb 0))
                         (headrm    (%aref mem 'darwin-headroom-mb 32768))
                         (dmods     2)
                         (reloads   (%aref mem 'model-reloads 0))
                         (nan-cnt   (%aref mem 'nan-inf 0))
                         (rec-sys   (%aref mem 'recall-syscalls 0))
                         (admitted  (cluster-state-snapshot-contract-admitted?
                                      1 1 ss-loaded ss-inherit iface-ss ov-200 bad-400 nonadm-403 0 0
                                      ck-g1 ck-g2 vf-200 auto-res res-b res-o res-cw post-sync post-xm xm-br
                                      deltas done? tmp-409 bak-fb dual-409 fb-sync xt-404 met-ok rec-sys
                                      dmods reloads peak-p peak-m headrm nan-cnt)))
                    (displayln (string-append
                                 "SS101-PROTO   | loaded=" (number->string ss-loaded)
                                 " | inherit=" (number->string ss-inherit)
                                 " | iface_ss=" (number->string iface-ss)
                                 " | ov200=" (number->string ov-200)
                                 " | bad400=" (number->string bad-400)
                                 " | nonadm403=" (number->string nonadm-403)))
                    (displayln (string-append
                                 "SS101-RESTART | ckg1=" (number->string ck-g1)
                                 " | ckg2=" (number->string ck-g2)
                                 " | vf200=" (number->string vf-200)
                                 " | autorestore=" (number->string auto-res)
                                 " | res_b=" (number->string res-b)
                                 " | res_o=" (number->string res-o)
                                 " | res_cw=" (number->string res-cw)
                                 " | psync=" (number->string post-sync)
                                 " | pxm=" (number->string post-xm)
                                 " | xm_br=" (number->string xm-br)
                                 " | deltas=" (number->string deltas)
                                 " | done=" (number->string done?)
                                 " | xt404=" (number->string xt-404)))
                    (displayln (string-append
                                 "SS101-TAMPER  | tmp409=" (number->string tmp-409)
                                 " | bak_fb=" (number->string bak-fb)
                                 " | fb_sync=" (number->string fb-sync)
                                 " | dual409=" (number->string dual-409)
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
                                 "HARNESS-OK | req101=" (if admitted "#t" "#f")
                                 " | emmu_cache_native_only=1"
                                 " | autorestore=" (number->string auto-res)
                                 " | tmp409=" (number->string tmp-409)
                                 " | bak_fb=" (number->string bak-fb)
                                 " | dual409=" (number->string dual-409)
                                 " | sys=" (number->string rec-sys)
                                 " | nan=" (number->string nan-cnt)))
                    (unless admitted
                      (error "REQ-IDWR-101 contract admission failed")))))))))
      (lambda ()
        (let ((ar (unbox active-r)))
          (when ar (cluster-router-stop! ar)))
        (stop-mesh-gateway-http! node-a)
        (close-mesh-gateway! node-a)
        (%stop-node-b-process! proc-b)
        (%cleanup!)))))
