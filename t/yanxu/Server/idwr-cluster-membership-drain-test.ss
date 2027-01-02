;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Multi-Node Dual-Model (42.66 GiB Co-Resident per Node)
;;; Proof Test for REQ-IDWR-97: Declarative JSON-Proto Dynamic Cluster Membership,
;;; Proactive Zero-Loss Node Drain & Rolling Scale-In/Scale-Out Pool Control
;;; (`t/yanxu/Server/idwr-cluster-membership-drain-test.ss`,
;;; 278-Mutant CBMC Z3 / 44th SysML v2 Milestone).

(import :std/encoding/json
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")

(def PORT-ROUTER 19620)
(def PORT-NODE-A 19621)
(def PORT-NODE-B 19622)

(def PACK-A   "/tmp/idwr_req97_nodea.kpack")
(def PACK-B   "/tmp/idwr_req97_nodeb.kpack")
(def POLICY   "/tmp/idwr_req97_tenant_policy.json")
(def MPOL-OK  "/tmp/idwr_req97_membership_override.json")
(def MPOL-BAD "/tmp/idwr_req97_membership_bad.json")

(def ADMIN-TOK "tok-admin-memdrain-secret")
(def TEN-A-TOK "tok-tenant-a-memdrain-secret")
(def TEN-B-TOK "tok-tenant-b-memdrain-secret")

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
                  POLICY MPOL-OK MPOL-BAD)))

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
  (%write-file MPOL-OK
    (http-json-encode
      (list->hash-table
        '(("membership-id" . "k8s-gie-dynamic-pool-drain-tuned")
          ("max-evacuate-per-drain" . 128)))))
  (%write-file MPOL-BAD
    (http-json-encode
      (list->hash-table
        '(("emmu-native-only" . #f)
          ("sleep-level" . 9)))))

  ;; Spawn independent OS-process Node B BEFORE initializing Metal GPU in Node A (macOS safety).
  (let* ((node-b-proc
           (open-process
             (list path: "gxi"
                   arguments: (list "server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss"
                                    "--port" (number->string PORT-NODE-B)
                                    "--node-id" "node-b-drain"
                                    "--pack-path" PACK-B
                                    "--tenant-policy-file" POLICY)
                   stdout-redirection: #f
                   stderr-redirection: #f)))
         (gw-a
           (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                               port: PORT-NODE-A pack-path: PACK-A fresh-pack?: #t))
         (router #f))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (gateway-set-node-id! gw-a "node-a-drain")
        (tenant-auth-policy-load-file! gw-a POLICY)
        (start-mesh-gateway-http! gw-a)
        (unless (and (%wait-ready! PORT-NODE-A 40)
                     (%wait-ready! PORT-NODE-B 160))
          (error "nodes failed readiness"))

        ;; Boot EPP Cluster Router initially with Node A ONLY (dynamic scale-out adds Node B!).
        (set! router
          (make-cluster-router-epp
            port: PORT-ROUTER
            backends: (list (string-append "http://127.0.0.1:" (number->string PORT-NODE-A)))
            admin-token: ADMIN-TOK))
        (cluster-router-start! router)
        (unless (%wait-ready! PORT-ROUTER 40)
          (error "router failed readiness"))

        ;; 1. Verify strongly-typed POO Record Contract JSON-Proto + Unified Interface + Admin Auth.
        (let* ((mdef       (cluster-membership-proto-default))
               (mloaded    (if (and (string=? (.ref mdef 'membership-id) "k8s-gie-dynamic-pool-drain-v1")
                                    (.ref mdef 'emmu-native-only)) 1 0))
               (iface-raw  (%http-req PORT-ROUTER "GET" "/v1/cluster/interface" "" ADMIN-TOK))
               (iface-obj  (http-json-parse (%http-body iface-raw)))
               (iface-mem  (hash-get iface-obj "cluster-membership"))
               (iface-ok   (if (and (= (%http-status iface-raw) 200)
                                    (hash-table? iface-mem)
                                    (string=? (http-json-extract-str iface-mem "membership-id" "")
                                              "k8s-gie-dynamic-pool-drain-v1")
                                    (http-json-extract-bool iface-mem "emmu-native-only" #f))
                             1 0))
               (nonadm-r   (%http-req PORT-ROUTER "POST" "/admin/cluster/membership/load"
                                      (http-json-encode (list->hash-table `(("path" . ,MPOL-OK))))
                                      TEN-A-TOK))
               (nonadm-403 (if (= (%http-status nonadm-r) 403) 1 0))
               (ov-raw     (%http-req PORT-ROUTER "POST" "/admin/cluster/membership/load"
                                      (http-json-encode (list->hash-table `(("path" . ,MPOL-OK))))
                                      ADMIN-TOK))
               (ov-obj     (http-json-parse (%http-body ov-raw)))
               (ov-mem     (hash-get ov-obj "cluster_membership"))
               (ov-200     (if (= (%http-status ov-raw) 200) 1 0))
               (inherit-ok (if (and (hash-table? ov-mem)
                                    (string=? (http-json-extract-str ov-mem "membership-id" "")
                                              "k8s-gie-dynamic-pool-drain-tuned")
                                    (= (http-json-extract-int ov-mem "max-evacuate-per-drain" 0) 128)
                                    (http-json-extract-bool ov-mem "forbid-drain-last-healthy" #f)
                                    (http-json-extract-bool ov-mem "emmu-native-only" #f))
                             1 0))
               (bad-raw    (%http-req PORT-ROUTER "POST" "/admin/cluster/membership/load"
                                      (http-json-encode (list->hash-table `(("path" . ,MPOL-BAD))))
                                      ADMIN-TOK))
               (bad-400    (if (= (%http-status bad-raw) 400) 1 0))

               ;; 2. Refuse draining the last healthy node (409 Conflict).
               (url-a      (string-append "http://127.0.0.1:" (number->string PORT-NODE-A)))
               (url-b      (string-append "http://127.0.0.1:" (number->string PORT-NODE-B)))
               (last-drn-r (%http-req PORT-ROUTER "POST" "/admin/cluster/nodes/drain"
                                      (http-json-encode (list->hash-table `(("url" . ,url-a))))
                                      ADMIN-TOK))
               (last-d-409 (if (= (%http-status last-drn-r) 409) 1 0))

               ;; 3. Seed Tenant A (1001) & Tenant B (2002) stateful responses onto Node A via Router.
               (ta-r1      (%http-req PORT-ROUTER "POST" "/v1/responses"
                                      (http-json-encode
                                        (list->hash-table
                                          '(("model" . "qwen4-35b-a3b")
                                            ("input" . "Tenant Alpha mission alpha-drain-secret-phrase")
                                            ("max_output_tokens" . 4))))
                                      TEN-A-TOK))
               (ta-id1     (http-json-extract-str (http-json-parse (%http-body ta-r1)) "id" ""))
               (tb-r1      (%http-req PORT-ROUTER "POST" "/v1/responses"
                                      (http-json-encode
                                        (list->hash-table
                                          '(("model" . "gemma-4-26b-a4b")
                                            ("input" . "Tenant Beta mission beta-drain-secret-phrase")
                                            ("max_output_tokens" . 4))))
                                      TEN-B-TOK))
               (tb-id1     (http-json-extract-str (http-json-parse (%http-body tb-r1)) "id" ""))

               ;; 4. Verify secret-free backend inventory (non-admin 403, admin 200, zero secrets/prompts).
               (inv-na     (%http-req PORT-NODE-A "GET" "/v1/cluster/state/inventory" "" TEN-A-TOK))
               (inv-r      (%http-req PORT-NODE-A "GET" "/v1/cluster/state/inventory" "" ADMIN-TOK))
               (inv-body   (%http-body inv-r))
               (inv-obj    (http-json-parse inv-body))
               (inv-sfree  (if (and (= (%http-status inv-na) 403)
                                    (= (%http-status inv-r) 200)
                                    (>= (http-json-extract-int inv-obj "count" 0) 2)
                                    (not (http-str-find-sub inv-body "alpha-drain-secret-phrase" 0))
                                    (not (http-str-find-sub inv-body "beta-drain-secret-phrase" 0))
                                    (not (http-str-find-sub inv-body ADMIN-TOK 0))
                                    (not (http-str-find-sub inv-body TEN-A-TOK 0)))
                             1 0))

               ;; 5. Dynamic scale-out: register bad URL (400), register Node B (200), duplicate (400).
               (pv0        (%aref (cluster-router-stats-alist router) 'pool-version 1))
               (reg-bad-r  (%http-req PORT-ROUTER "POST" "/admin/cluster/nodes/register"
                                      (http-json-encode (list->hash-table '(("url" . "http://127.0.0.1:19699"))))
                                      ADMIN-TOK))
               (reg-b400   (if (= (%http-status reg-bad-r) 400) 1 0))
               (reg-ok-r   (%http-req PORT-ROUTER "POST" "/admin/cluster/nodes/register"
                                      (http-json-encode (list->hash-table `(("url" . ,url-b))))
                                      ADMIN-TOK))
               (reg-obj    (http-json-parse (%http-body reg-ok-r)))
               (pv1        (http-json-extract-int reg-obj "pool_version" 0))
               (reg-dup-r  (%http-req PORT-ROUTER "POST" "/admin/cluster/nodes/register"
                                      (http-json-encode (list->hash-table `(("url" . ,url-b))))
                                      ADMIN-TOK))
               (reg-200    (if (and (= (%http-status reg-ok-r) 200)
                                    (= (%http-status reg-dup-r) 400)
                                    (= (http-json-extract-int reg-obj "node_count" 0) 2))
                             1 0))

               ;; 6. Refuse deregister of active non-drained Node A (409 Conflict).
               (der-act-r  (%http-req PORT-ROUTER "POST" "/admin/cluster/nodes/deregister"
                                      (http-json-encode (list->hash-table `(("url" . ,url-a))))
                                      ADMIN-TOK))
               (der-a-409  (if (= (%http-status der-act-r) 409) 1 0))

               ;; 7. Proactive Zero-Loss Node Drain of Node A -> evacuates Tenant A + Tenant B to Node B & sleeps Node A.
               (drn-r      (%http-req PORT-ROUTER "POST" "/admin/cluster/nodes/drain"
                                      (http-json-encode (list->hash-table `(("url" . ,url-a))))
                                      ADMIN-TOK))
               (drn-obj    (http-json-parse (%http-body drn-r)))
               (drn-200    (if (and (= (%http-status drn-r) 200)
                                    (string=? (http-json-extract-str drn-obj "node_state" "") "drained")
                                    (http-json-extract-bool drn-obj "slept" #f))
                             1 0))
               (evac-cnt   (http-json-extract-int drn-obj "evacuated_count" 0))
               (pv2        (http-json-extract-int drn-obj "pool_version" 0))

               ;; 8. Post-drain ZERO-LOSS continuations directly on Node B (sync same-model + SSE cross-model + xtenant 404).
               (ta-r2      (%http-req PORT-ROUTER "POST" "/v1/responses"
                                      (http-json-encode
                                        (list->hash-table
                                          `(("model" . "qwen4-35b-a3b")
                                            ("previous_response_id" . ,ta-id1)
                                            ("input" . "Continue Tenant Alpha after proactive drain")
                                            ("max_output_tokens" . 4))))
                                      TEN-A-TOK))
               (post-sync  (if (and (= (%http-status ta-r2) 200)
                                    (%hdr-contains? ta-r2 "x-routed-node-id: node-b-drain")
                                    (%hdr-contains? ta-r2 "x-router-decision: hot_emmu_resident")
                                    (%hdr-contains? ta-r2 "x-router-failover: false"))
                             1 0))
               (tb-r2      (%http-req PORT-ROUTER "POST" "/v1/responses"
                                      (http-json-encode
                                        (list->hash-table
                                          `(("model" . "qwen4-35b-a3b")
                                            ("previous_response_id" . ,tb-id1)
                                            ("input" . "Cross-model Qwen SSE continuation after proactive drain")
                                            ("stream" . #t)
                                            ("max_output_tokens" . 4))))
                                      TEN-B-TOK))
               (post-sse   (if (and (= (%http-status tb-r2) 200)
                                    (%hdr-contains? tb-r2 "x-routed-node-id: node-b-drain")
                                    (%hdr-contains? tb-r2 "x-router-failover: false"))
                             1 0))
               (post-xm    (if (%hdr-contains? tb-r2 "x-router-decision: cross_model_spectral_bridge") 1 0))
               (sse-deltas (%count-substr (%http-body tb-r2) "event: response.output_text.delta"))
               (sse-done   (if (http-str-find-sub (%http-body tb-r2) "data: [DONE]" 0) 1 0))
               (xt-r       (%http-req PORT-ROUTER "POST" "/v1/responses"
                                      (http-json-encode
                                        (list->hash-table
                                          `(("model" . "qwen4-35b-a3b")
                                            ("previous_response_id" . ,ta-id1)
                                            ("input" . "Cross-tenant hijack attempt after drain")
                                            ("max_output_tokens" . 4))))
                                      TEN-B-TOK))
               (xt-404     (if (= (%http-status xt-r) 404) 1 0))

               ;; 9. Clean deregister of drained Node A (200 OK) -> pool_version increments monotonically.
               (der-ok-r   (%http-req PORT-ROUTER "POST" "/admin/cluster/nodes/deregister"
                                      (http-json-encode (list->hash-table `(("url" . ,url-a))))
                                      ADMIN-TOK))
               (der-obj    (http-json-parse (%http-body der-ok-r)))
               (pv3        (http-json-extract-int der-obj "pool_version" 0))
               (der-d-200  (if (and (= (%http-status der-ok-r) 200)
                                    (= (http-json-extract-int der-obj "node_count" 0) 1))
                             1 0))
               (pver-mono  (if (and (< pv0 pv1) (< pv1 pv2) (< pv2 pv3)) 1 0))

               ;; 10. Prometheus metrics & 4-metric Darwin memory telemetry.
               (met-r      (%http-req PORT-ROUTER "GET" "/metrics" "" #f))
               (met-body   (%http-body met-r))
               (met-ok     (if (and (= (%http-status met-r) 200)
                                    (http-str-find-sub met-body "epp_router_pool_version 4" 0)
                                    (http-str-find-sub met-body "epp_router_proactive_evacuations_total 2" 0)
                                    (http-str-find-sub met-body "epp_router_node_registrations_total 1" 0)
                                    (http-str-find-sub met-body "epp_router_node_deregistrations_total 1" 0))
                             1 0))
               (tel-a      (mesh-gateway-telemetry-alist gw-a))
               (peak-phys  (%aref tel-a 'peak-phys-mb 0))
               (res-mb     (%aref tel-a 'last-resident-mb 0))
               (peak-mtl   (%aref tel-a 'peak-mtl-mb 0))
               (headroom   (%aref tel-a 'darwin-headroom-mb 0))
               (dist-mod   (%aref tel-a 'distinct-models-served 0))
               (reloads    (%aref tel-a 'model-reload-count 0))
               (nan-inf    (%aref tel-a 'total-nan-inf 0))
               (rec-sys    (%aref tel-a 'pack-restore-syscalls 0))
               (admitted?
                 (cluster-membership-drain-contract-admitted?
                   1 1 mloaded inherit-ok iface-ok ov-200 bad-400 nonadm-403
                   reg-200 reg-b400 pver-mono 0 0
                   inv-sfree drn-200 evac-cnt post-sync post-sse post-xm sse-deltas sse-done
                   xt-404 der-a-409 der-d-200 last-d-409 met-ok rec-sys
                   dist-mod reloads peak-phys peak-mtl headroom nan-inf)))

          (displayln "MD97-PROTO  | loaded=" mloaded " | inherit=" inherit-ok
                     " | iface_mem=" iface-ok " | ov200=" ov-200 " | bad400=" bad-400
                     " | nonadm403=" nonadm-403)
          (displayln "MD97-POOL   | reg200=" reg-200 " | reg_bad400=" reg-b400
                     " | last_drn409=" last-d-409 " | der_act409=" der-a-409
                     " | der_drn200=" der-d-200 " | pver=" pv0 "->" pv1 "->" pv2 "->" pv3)
          (displayln "MD97-DRAIN  | inv_sfree=" inv-sfree " | drain200=" drn-200
                     " | evac=" evac-cnt " | sync200=" post-sync " | sse200=" post-sse
                     " | xm_bridge=" post-xm " | sse_deltas=" sse-deltas " | sse_done=" sse-done
                     " | xt404=" xt-404 " | metrics=" met-ok)
          (displayln "MEM-4METRIC-42G | peak_phys=" peak-phys "MiB | resident=" res-mb
                     "MiB | peak_mtl=" peak-mtl "MiB | darwin_headroom=" headroom
                     "MiB | distinct_models=" dist-mod " | reloads=" reloads " | nan=" nan-inf)
          (displayln "HARNESS-OK | req97=" admitted? " | emmu_cache_native_only=1"
                     " | evac=" evac-cnt " | pver=" pv3 " | xt_404=" xt-404
                     " | sys=" rec-sys " | nan=" nan-inf)
          (unless admitted?
            (error "REQ-IDWR-97 contract failed!"))))
      (lambda ()
        (when router (with-exception-catcher (lambda (_e) #f) (lambda () (cluster-router-stop! router))))
        (with-exception-catcher (lambda (_e) #f) (lambda () (stop-mesh-gateway-http! gw-a)))
        (with-exception-catcher (lambda (_e) #f) (lambda () (close-mesh-gateway! gw-a)))
        (with-exception-catcher (lambda (_e) #f)
          (lambda ()
            (let ((pid (process-pid node-b-proc)))
              (shell-command (string-append "kill -TERM " (number->string pid) " 2>/dev/null || true")))
            (process-status node-b-proc)))
        (%cleanup!)))))
