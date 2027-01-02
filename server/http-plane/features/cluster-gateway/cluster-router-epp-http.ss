;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-http
;;; Feature:   HTTP/SSE proxy transport, backend health/affinity probing,
;;;            sleeping-state migration, Prometheus metrics formatting, admin
;;;            route handlers, and CAS-guarded TCP listener start/stop for the
;;;            Multi-Node EMMU Cluster Router EPP.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`.

(export cluster-router-probe-all-backends
        cluster-router-try-migrate-sleeping-state!
        cluster-router-proxy-sse-request!
        cluster-router-format-metrics
        cluster-router-handle-client!
        cluster-router-start!
        cluster-router-stop!
        cluster-router-epp-http-fault-count reset-cluster-router-epp-http-fault-count!)

(import (only-in :clan/poo/object .@ .ref)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-rollout-orchestrator
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-state-snapshot
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-scoring
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-state
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-server-make-dynamic-mux host-http-dynamic-mux-set-handler!
                 host-http-server-start! host-http-server-stop!
                 host-http-request-method host-http-request-target
                 host-http-request-header host-http-request-read-body-utf8
                 host-transport-localhost4 host-transport-inet-address host-transport-string->address)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address host-port-close!)
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops)

(def *cluster-router-epp-http-fault-count* (make-atomic-fxbox 0))
(def (cluster-router-epp-http-fault-count) (atomic-fxbox-ref *cluster-router-epp-http-fault-count* (memory-order acquire)))
(def (reset-cluster-router-epp-http-fault-count!) (atomic-fxbox-set! *cluster-router-epp-http-fault-count* 0 (memory-order release)) (void))
(def (%cluster-router-epp-http-record-fault-false! _e) (atomic-fxbox-fetch-add! *cluster-router-epp-http-fault-count* 1 (memory-order relaxed)) #f)

(def (%epp-default-model-id fallback)
  ((.@ (.@ IdwrMeshGatewayFeatures. governed-reload) default-model-id) fallback))

(def (%epp-prefix-item-match? (pfx : :string) (path : :string)) => :boolean
  (let ((pn (string-length pfx))
        (sn (string-length path)))
    (and (fx> sn pn)
         (http-str-prefix? pfx path)
         (let ((seg-len (fx- sn pn)))
           (and (not (and (fx= seg-len 1) (char=? (string-ref path pn) #\.)))
                (not (and (fx= seg-len 2)
                          (char=? (string-ref path pn) #\.)
                          (char=? (string-ref path (fx+ pn 1)) #\.)))
                (let lp ((i pn))
                  (if (fx>= i sn)
                    #t
                    (let* ((c  (string-ref path i))
                           (ci (char->integer c)))
                      (if (or (fx<= ci 32) (fx= ci 127)
                              (char=? c #\/) (char=? c #\\)
                              (char=? c #\%) (char=? c #\#) (char=? c #\?))
                        #f
                        (lp (fx+ i 1)))))))))))

(def (cluster-router-probe-all-backends r policy model prev-id cache-key bearer-tok)
  (let* ((probe-path (.ref policy 'probe-endpoint))
         (tok        (if (.ref policy 'forward-auth-header) bearer-tok #f))
         (payload    (http-json-encode
                       (list->hash-table
                         `(("model"                . ,model)
                           ("previous_response_id" . ,prev-id)
                           ("prompt_cache_key"     . ,cache-key))))))
    (map (lambda (b)
           (let* ((bix (router-aref b 'idx 0))
                  (drn (cluster-router-backend-draining? r bix))
                  (drd (cluster-router-backend-drained? r bix))
                  (qrn (cluster-router-backend-quarantined? r bix)))
             (if (and qrn (= (string-length prev-id) 0))
               `((backend          . ,b)
                 (idx              . ,bix)
                 (status           . 503)
                 (ok               . #f)
                 (healthy          . #f)
                 (draining         . ,drn)
                 (drained          . ,drd)
                 (quarantined      . #t)
                 (sleeping         . #f)
                 (resident         . #f)
                 (handoff-eligible . #f)
                 (tenant-domain    . 0)
                 (node-id          . ,(string-append "node-" (number->string bix)))
                 (locality         . "quarantined")
                 (inflight         . 999))
               (let* ((res (router-backend-http-request b "POST" probe-path payload tok))
                      (st  (router-aref res 'status 502))
                      (ok? (and (router-aref res 'ok #f) (= st 200)))
                      (obj (if ok? (http-json-parse (router-aref res 'body "")) (make-hash-table)))
                      (nid (http-json-extract-str obj "node_id"
                             (string-append "node-" (number->string bix))))
                      (slp (if ok? (http-json-extract-bool obj "is_sleeping" #f) #f))
                      (res? (if ok? (http-json-extract-bool obj "resident" #f) #f))
                      (he? (if ok? (http-json-extract-bool obj "handoff_eligible" #f) #f))
                      (dom (if ok? (http-json-extract-int obj "tenant_domain" 0) 0))
                      (loc (if ok? (http-json-extract-str obj "locality" "cold_miss") "unreachable"))
                      (inf (if ok? (http-json-extract-int obj "active_inflight" 0) 999)))
                 `((backend          . ,b)
                   (idx              . ,bix)
                   (status           . ,st)
                   (ok               . ,ok?)
                   (healthy          . ,(and ok? (not slp) (not drn) (not drd) (not qrn)))
                   (draining         . ,drn)
                   (drained          . ,drd)
                   (quarantined      . ,qrn)
                   (sleeping         . ,slp)
                   (resident         . ,res?)
                   (handoff-eligible . ,he?)
                   (tenant-domain    . ,dom)
                   (node-id          . ,nid)
                   (locality         . ,loc)
                   (inflight         . ,inf))))))
         (cluster-router-backends r))))

(def (cluster-router-try-migrate-sleeping-state! r hproto src-pr dst-pr prev-id bearer-tok)
  (let* ((src-b   (router-aref src-pr 'backend #f))
         (dst-b   (router-aref dst-pr 'backend #f))
         (src-nid (router-aref src-pr 'node-id ""))
         (dst-idx (router-aref dst-pr 'idx 0))
         (src-dom (router-aref src-pr 'tenant-domain 0))
         (adm-tok (.@ r admin-token))
         (exp-ep  (.ref hproto 'export-endpoint))
         (imp-ep  (.ref hproto 'import-endpoint))
         (exp-req (http-json-encode
                    (list->hash-table
                      `(("response_id"            . ,prev-id)
                        ("expected_tenant_domain" . ,src-dom)))))
         (exp-res (router-backend-http-request src-b "POST" exp-ep exp-req adm-tok)))
    (if (not (and (router-aref exp-res 'ok #f) (= (router-aref exp-res 'status 502) 200)))
      (begin
        (cluster-router-bump-counter! r 'state-migration-failures-atomic 1)
        '((ok . #f)))
      (let* ((exp-obj (http-json-parse (router-aref exp-res 'body "")))
             (env     (hash-get exp-obj "envelope"))
             (seal    (http-json-extract-str exp-obj "envelope_sha256" "")))
        (if (not (hash-table? env))
          (begin
            (cluster-router-bump-counter! r 'state-migration-failures-atomic 1)
            '((ok . #f)))
          (let* ((imp-req (http-json-encode (list->hash-table `(("envelope" . ,env)))))
                 (imp-res (router-backend-http-request dst-b "POST" imp-ep imp-req adm-tok)))
            (if (and (router-aref imp-res 'ok #f) (= (router-aref imp-res 'status 502) 200))
              (begin
                (cluster-router-record-owner! r bearer-tok prev-id dst-idx)
                (cluster-router-bump-counter! r 'state-migrations-atomic 1)
                `((ok . #t) (source-node-id . ,src-nid) (envelope-sha256 . ,seal)))
              (begin
                (cluster-router-bump-counter! r 'state-migration-failures-atomic 1)
                '((ok . #f))))))))))

(def (cluster-router-proxy-sse-request! r policy conn backend node-id body bearer-tok failover? decision extra-mig-hdrs)
  (with-exception-catcher
    (lambda (_e) `((ok . #f) (status . 502) (streamed . #f)))
    (lambda ()
      (let* ((host    (router-aref backend 'host (host-default-loopback-address)))
             (port    (router-aref backend 'port 80))
             (bidx    (router-aref backend 'idx 0))
             (fwd-tok (if (.ref policy 'forward-auth-header) bearer-tok #f))
             (p       (host-transport-open-tcp-client (list server-address: host port-number: port char-encoding: 'UTF-8)))
             (blen    (u8vector-length (string->utf8 body))))
        (dynamic-wind
          (lambda () #t)
          (lambda ()
            (display (string-append "POST /v1/responses HTTP/1.1\r\n"
                                    "Host: " host ":" (number->string port) "\r\n"
                                    (if (and (string? fwd-tok) (> (string-length fwd-tok) 0))
                                      (string-append "Authorization: Bearer " fwd-tok "\r\n")
                                      "")
                                    "Content-Type: application/json\r\n"
                                    "Content-Length: " (number->string blen) "\r\n"
                                    "Connection: close\r\n\r\n"
                                    body)
                     p)
            (force-output p)
            (let ((sline (read-line p)))
              (if (eof-object? sline)
                `((ok . #f) (status . 502) (streamed . #f))
                (let* ((st      (router-parse-http-status sline))
                       (code    (car st))
                       (st-str  (cdr st))
                       (bhdrs   (router-read-http-headers p))
                       (ctype   (router-header-ref bhdrs "content-type" "application/json"))
                       (fail-st (.ref policy 'failover-on-status)))
                  (if (router-member-int? code fail-st)
                    `((ok . #f) (status . ,code) (streamed . #f))
                    (let* ((extra (append (router-filter-proxy-headers bhdrs)
                                          extra-mig-hdrs
                                          `((,(.ref policy 'routed-node-header)    . ,node-id)
                                            (,(.ref policy 'failover-header)       . ,(if failover? "true" "false"))
                                            (,(.ref policy 'routing-reason-header) . ,decision)
                                            ("X-Router-Policy-ID"                  . ,(.ref policy 'policy-id))))))
                      (if (http-str-find-sub (string-downcase ctype) "text/event-stream" 0)
                        (let ((sse-out (mesh-http-begin-sse! conn st-str extra)))
                          (let lp ((deltas 0) (done-ok? #f))
                            (let ((ln (read-line p)))
                              (if (eof-object? ln)
                                (begin
                                  (cluster-router-bump-counter! r 'sse-streams-atomic 1)
                                  (when (fx> deltas 0)
                                    (cluster-router-bump-counter! r 'sse-deltas-atomic deltas))
                                  (when done-ok?
                                    (cluster-router-bump-counter! r 'sse-done-atomic 1))
                                  `((ok . #t) (status . ,code) (streamed . #t)))
                                (let* ((cl     (router-strip-cr ln))
                                       (d-next (if (http-str-find-sub cl "response.output_text.delta" 0)
                                                 (fx+ deltas 1) deltas))
                                       (dn-nxt (or done-ok? (string=? cl "data: [DONE]"))))
                                  (when (and (> (string-length cl) 6)
                                             (string-prefix? "data: " cl)
                                             (not (string=? cl "data: [DONE]")))
                                    (let* ((ev   (http-json-parse (substring cl 6 (string-length cl))))
                                           (robj (hash-get ev "response"))
                                           (rid  (and (hash-table? robj) (hash-get robj "id"))))
                                      (when (string? rid)
                                        (cluster-router-record-owner! r bearer-tok rid bidx))))
                                  (mesh-http-write-sse-line! sse-out cl)
                                  (lp d-next dn-nxt))))))
                        (let ((bbody (router-read-all-string p)))
                          (when (= code 200)
                            (let* ((j (http-json-parse bbody)) (rid (hash-get j "id")))
                              (when (string? rid)
                                (cluster-router-record-owner! r bearer-tok rid bidx))))
                          (http-write-json-response conn st-str bbody extra-headers: extra)
                          `((ok . #t) (status . ,code) (streamed . #t))))))))))
          (lambda () (with-exception-catcher %cluster-router-epp-http-record-fault-false! (lambda () (host-port-close! p)))))))))

(def (%handle-responses-post! r conn req body bearer-tok)
  (cluster-router-bump-counter! r 'requests-atomic 1)
  (let ((pre-inflight (cluster-traffic-governance-enter-inflight! r)))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (let-values (((policy _pver) (cluster-router-policy-snapshot r)))
          (let* ((obj       (http-json-parse body))
                 (model     (http-json-extract-str obj "model" (%epp-default-model-id "")))
                 (prev-id   (http-json-extract-str obj "previous_response_id" ""))
                 (cache-key (http-json-extract-str obj "prompt_cache_key" ""))
                 (stream?   (http-json-extract-bool obj "stream" #f))
                 (probes    (cluster-router-probe-all-backends r policy model prev-id cache-key bearer-tok))
                 (unauth?   (let lp ((xs probes))
                              (cond ((null? xs) #f)
                                    ((= (router-aref (car xs) 'status 200) 401) #t)
                                    (else (lp (cdr xs)))))))
            (cluster-router-update-health-snapshot! r probes)
            (cond
             (unauth?
              (http-write-json-response conn "401 Unauthorized"
                (list->hash-table '(("ok" . #f) ("error" . "unauthorized")))))
             ((not (cluster-traffic-governance-admit-request! r conn req bearer-tok probes pre-inflight))
              #f)
             (else
              (let* ((n-back     (max 1 (length (cluster-router-backends r))))
                     (exp-own    (cluster-router-lookup-owner r bearer-tok prev-id))
                     (rr-cur     (cluster-router-peek-rr-cursor r))
                     (pref-idx   (or exp-own rr-cur))
                     (pref-pr    (let lp ((xs probes))
                                   (cond ((null? xs) #f)
                                         ((= (router-aref (car xs) 'idx -1) pref-idx) (car xs))
                                         (else (lp (cdr xs))))))
                     (pref-down? (and pref-pr (not (router-aref pref-pr 'healthy #f))))
                     (healthy    (let lp ((xs probes) (out '()))
                                   (if (null? xs) (reverse out)
                                     (lp (cdr xs)
                                         (if (router-aref (car xs) 'healthy #f) (cons (car xs) out) out)))))
                     (ranked     (cluster-router-sort-candidates healthy policy pref-idx n-back)))
                (if (null? ranked)
                  (http-write-json-response conn "503 Service Unavailable"
                    (list->hash-table '(("ok" . #f) ("error" . "no_healthy_backends") ("cache_engine" . "emmu-cache"))))
                  (let* ((top-loc   (router-aref (car ranked) 'locality "cold_miss"))
                         (can-pair  (cluster-traffic-governance-apply-canary! r ranked top-loc prev-id))
                         (ordered   (car can-pair))
                         (lane-hdrs (cdr can-pair))
                         (_         (when (string=? top-loc "cold_miss") (cluster-router-next-rr-cursor! r)))
                         (hproto    (atomic-box-ref (.@ r handoff-proto-box)))
                         (any-h-res (let lp ((xs healthy))
                                      (cond ((null? xs) #f)
                                            ((router-aref (car xs) 'resident #f) #t)
                                            (else (lp (cdr xs))))))
                         (mig-src   (and (> (string-length prev-id) 0)
                                         (not any-h-res)
                                         (let lp ((xs probes))
                                           (cond ((null? xs) #f)
                                                 ((router-aref (car xs) 'handoff-eligible #f) (car xs))
                                                 (else (lp (cdr xs)))))))
                         (mig-res   (if mig-src
                                      (cluster-router-try-migrate-sleeping-state! r hproto mig-src (car ordered) prev-id bearer-tok)
                                      '((ok . #f))))
                         (migrated? (router-aref mig-res 'ok #f))
                         (mig-hdrs  (if migrated?
                                      `((,(.ref hproto 'state-migrated-header) . "true")
                                        (,(.ref hproto 'source-node-header)    . ,(router-aref mig-res 'source-node-id ""))
                                        (,(.ref hproto 'envelope-seal-header)  . ,(router-aref mig-res 'envelope-sha256 "")))
                                      '()))
                         (max-tries (+ 1 (.ref policy 'max-failover-attempts)))
                         (fail-st   (.ref policy 'failover-on-status)))
                    (let try-lp ((cands ordered) (attempt 0))
                      (if (or (null? cands) (>= attempt max-tries))
                        (http-write-json-response conn "503 Service Unavailable"
                          (list->hash-table '(("ok" . #f) ("error" . "all_backends_failed"))))
                        (let* ((pr        (car cands))
                               (b         (router-aref pr 'backend #f))
                               (bidx      (router-aref pr 'idx 0))
                               (nid       (router-aref pr 'node-id "node-0"))
                               (loc       (router-aref pr 'locality "cold_miss"))
                               (failover? (or (> attempt 0) pref-down? migrated?))
                               (decision  (cluster-router-classify-decision attempt migrated? pref-down? loc))
                               (att-hdrs  (append (if (= attempt 0) mig-hdrs '()) lane-hdrs)))
                          (if stream?
                            (let ((sr (cluster-router-proxy-sse-request! r policy conn b nid body bearer-tok failover? decision att-hdrs)))
                              (if (router-aref sr 'ok #f)
                                (begin
                                  (when (string=? loc "hot_emmu_resident")
                                    (cluster-router-bump-counter! r 'affinity-hits-atomic 1))
                                  (when (string=? loc "cross_model_spectral_bridge")
                                    (cluster-router-bump-counter! r 'spectral-routes-atomic 1))
                                  (when failover?
                                    (cluster-router-bump-counter! r 'failovers-atomic 1))
                                  (when (and (= (router-aref sr 'status 200) 404) (> (string-length prev-id) 0))
                                    (cluster-router-bump-counter! r 'xtenant-rejects-atomic 1)))
                                (try-lp (cdr cands) (+ attempt 1))))
                            (let* ((fwd-tok (if (.ref policy 'forward-auth-header) bearer-tok #f))
                                   (res     (router-backend-http-request b "POST" "/v1/responses" body fwd-tok))
                                   (st      (router-aref res 'status 502)))
                              (if (or (not (router-aref res 'ok #f)) (router-member-int? st fail-st))
                                (try-lp (cdr cands) (+ attempt 1))
                                (let* ((bbody (router-aref res 'body ""))
                                       (bhdrs (router-aref res 'headers '()))
                                       (extra (append (router-filter-proxy-headers bhdrs)
                                                      att-hdrs
                                                      `((,(.ref policy 'routed-node-header)    . ,nid)
                                                        (,(.ref policy 'failover-header)       . ,(if failover? "true" "false"))
                                                        (,(.ref policy 'routing-reason-header) . ,decision)
                                                        ("X-Router-Policy-ID"                  . ,(.ref policy 'policy-id))))))
                                  (when (= st 200)
                                    (let* ((j (http-json-parse bbody)) (rid (hash-get j "id")))
                                      (when (string? rid)
                                        (cluster-router-record-owner! r bearer-tok rid bidx))))
                                  (when (and (= st 200) (string=? loc "hot_emmu_resident"))
                                    (cluster-router-bump-counter! r 'affinity-hits-atomic 1))
                                  (when (and (= st 200) (string=? loc "cross_model_spectral_bridge"))
                                    (cluster-router-bump-counter! r 'spectral-routes-atomic 1))
                                  (when (and (= st 200) failover?)
                                    (cluster-router-bump-counter! r 'failovers-atomic 1))
                                  (when (and (= st 404) (> (string-length prev-id) 0))
                                    (cluster-router-bump-counter! r 'xtenant-rejects-atomic 1))
                                  (http-write-json-response conn (router-aref res 'status-str "200 OK")
                                                            bbody extra-headers: extra))))))))))))))))
      (lambda () (cluster-traffic-governance-leave-inflight! r)))))

(def (%handle-responses-item! r conn method resp-id bearer-tok)
  (let-values (((policy _pver) (cluster-router-policy-snapshot r)))
    (let* ((fwd-tok (if (.ref policy 'forward-auth-header) bearer-tok #f))
           (own-idx (cluster-router-lookup-owner r bearer-tok resp-id))
           (all-bs  (cluster-router-backends r))
           (own-b   (and own-idx (cluster-router-lookup-backend-by-idx r own-idx)))
           (cands   (if own-b
                      (cons own-b
                            (let lp ((xs all-bs) (out '()))
                              (if (null? xs) (reverse out)
                                (lp (cdr xs)
                                    (if (= (router-aref (car xs) 'idx -1) own-idx) out (cons (car xs) out))))))
                      all-bs))
           (path    (string-append "/v1/responses/" resp-id)))
      (let lp ((xs cands))
        (if (null? xs)
          (http-write-json-response conn "404 Not Found"
            (list->hash-table '(("ok" . #f) ("error" . "response_not_found"))))
          (let* ((b   (car xs))
                 (res (router-backend-http-request b method path "" fwd-tok))
                 (st  (router-aref res 'status 502)))
            (if (or (= st 200) (= st 401) (= st 403))
              (begin
                (when (and (= st 200) (string=? method "DELETE"))
                  (cluster-router-forget-owner! r bearer-tok resp-id))
                (http-write-json-response conn (router-aref res 'status-str "200 OK")
                  (router-aref res 'body "")
                  extra-headers: `((,(.ref policy 'routed-node-header)
                                    . ,(string-append "node-" (number->string (router-aref b 'idx 0)))))))
              (lp (cdr xs)))))))))

(def (%handle-admin-nodes! r conn bearer-tok)
  (if (not (cluster-router-admin-authorized? r bearer-tok))
    (http-write-json-response conn "403 Forbidden"
      (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
    (let-values (((policy pver) (cluster-router-policy-snapshot r)))
      (let ((probes (cluster-router-probe-all-backends r policy (%epp-default-model-id "") "" "" bearer-tok)))
        (let-values (((healthy sleeping) (cluster-router-update-health-snapshot! r probes)))
          (http-write-json-response conn "200 OK"
            (list->hash-table
              `(("ok"                   . #t)
                ("cache_engine"         . "emmu-cache")
                ("policy_id"            . ,(.ref policy 'policy-id))
                ("policy_version"       . ,pver)
                ("pool_version"         . ,(atomic-box-ref (.@ r pool-version-box)))
                ("healthy_backends"     . ,healthy)
                ("sleeping_backends"    . ,sleeping)
                ("draining_backends"    . ,(cluster-router-draining-count r))
                ("quarantined_backends" . ,(cluster-router-quarantined-count r))
                ("nodes" . ,(map (lambda (pr)
                                   (let ((b (router-aref pr 'backend #f)))
                                     (list->hash-table
                                       `(("url"             . ,(router-aref b 'url ""))
                                         ("node_id"         . ,(router-aref pr 'node-id ""))
                                         ("healthy"         . ,(router-aref pr 'healthy #f))
                                         ("draining"        . ,(router-aref pr 'draining #f))
                                         ("drained"         . ,(router-aref pr 'drained #f))
                                         ("quarantined"     . ,(router-aref pr 'quarantined #f))
                                         ("is_sleeping"     . ,(router-aref pr 'sleeping #f))
                                         ("active_inflight" . ,(router-aref pr 'inflight 0))))))
                                 probes))))))))))

(def (%handle-admin-reload-policy! r conn body bearer-tok)
  (if (not (cluster-router-admin-authorized? r bearer-tok))
    (http-write-json-response conn "403 Forbidden"
      (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
    (let* ((obj  (http-json-parse body))
           (path (http-json-extract-str obj "path" ""))
           (spec (hash-get obj "spec"))
           (res  (cond
                  ((> (string-length path) 0) (cluster-router-reload-policy! r path: path))
                  ((hash-table? spec)         (cluster-router-reload-policy! r datum: spec))
                  (else '((ok . #f) (status . 400) (error . "missing_path_or_spec"))))))
      (if (router-aref res 'ok #f)
        (http-write-json-response conn "200 OK"
          (list->hash-table
            `(("ok"             . #t)
              ("cache_engine"   . "emmu-cache")
              ("policy_id"      . ,(router-aref res 'policy-id ""))
              ("policy_version" . ,(router-aref res 'policy-version 1))
              ("policy"         . ,(router-aref res 'policy-json (make-hash-table))))))
        (http-write-json-response conn "400 Bad Request"
          (list->hash-table `(("ok" . #f) ("error" . ,(router-aref res 'error "invalid_policy")))))))))

(def (cluster-router-format-metrics r)
  (let* ((st (cluster-router-stats-alist r))
         (g  (lambda (k) (number->string (router-aref st k 0)))))
    (string-append
      "# TYPE epp_router_requests_total counter\n"
      "epp_router_requests_total " (g 'requests) "\n"
      "# TYPE epp_router_affinity_hits_total counter\n"
      "epp_router_affinity_hits_total " (g 'affinity-hits) "\n"
      "# TYPE epp_router_spectral_bridge_routes_total counter\n"
      "epp_router_spectral_bridge_routes_total " (g 'spectral-routes) "\n"
      "# TYPE epp_router_sse_streams_total counter\n"
      "epp_router_sse_streams_total " (g 'sse-streams) "\n"
      "# TYPE epp_router_failovers_total counter\n"
      "epp_router_failovers_total " (g 'failovers) "\n"
      "# TYPE epp_router_xtenant_rejects_total counter\n"
      "epp_router_xtenant_rejects_total " (g 'xtenant-rejects) "\n"
      "# TYPE epp_router_healthy_backends gauge\n"
      "epp_router_healthy_backends " (g 'healthy-backends) "\n"
      "# TYPE epp_router_sleeping_backends gauge\n"
      "epp_router_sleeping_backends " (g 'sleeping-backends) "\n"
      "# TYPE epp_router_policy_version gauge\n"
      "epp_router_policy_version " (g 'policy-version) "\n"
      "# TYPE epp_router_state_migrations_total counter\n"
      "epp_router_state_migrations_total " (g 'state-migrations) "\n"
      "# TYPE epp_router_state_migration_failures_total counter\n"
      "epp_router_state_migration_failures_total " (g 'state-migration-failures) "\n"
      "# TYPE epp_router_owner_evictions_total counter\n"
      "epp_router_owner_evictions_total " (g 'owner-evictions) "\n"
      "# TYPE epp_router_pool_version gauge\n"
      "epp_router_pool_version " (g 'pool-version) "\n"
      "# TYPE epp_router_draining_backends gauge\n"
      "epp_router_draining_backends " (g 'draining-backends) "\n"
      "# TYPE epp_router_proactive_evacuations_total counter\n"
      "epp_router_proactive_evacuations_total " (g 'proactive-evacuations) "\n"
      "# TYPE epp_router_node_registrations_total counter\n"
      "epp_router_node_registrations_total " (g 'node-registrations) "\n"
      "# TYPE epp_router_node_deregistrations_total counter\n"
      "epp_router_node_deregistrations_total " (g 'node-deregistrations) "\n"
      (cluster-health-rebalance-format-metrics r)
      (cluster-traffic-governance-format-metrics r)
      (cluster-rollout-orchestrator-format-metrics r)
      (cluster-state-snapshot-format-metrics r))))

(def (%handle-proxy-passthrough! r conn method path bearer-tok)
  (let-values (((policy _pver) (cluster-router-policy-snapshot r)))
    (let ((fwd-tok (if (.ref policy 'forward-auth-header) bearer-tok #f)))
      (let lp ((xs (cluster-router-backends r)))
        (if (null? xs)
          (http-write-json-response conn "503 Service Unavailable"
            (list->hash-table '(("ok" . #f) ("error" . "no_healthy_backends"))))
          (let ((res (router-backend-http-request (car xs) method path "" fwd-tok)))
            (if (router-aref res 'ok #f)
              (http-write-json-response conn (router-aref res 'status-str "200 OK") (router-aref res 'body ""))
              (lp (cdr xs)))))))))

(def (%cluster-router-dispatch-parsed! r conn req method path body bearer)
  (let ((adm? (cluster-router-admin-authorized? r bearer)))
    (cond
     ((and (string=? method "GET") (string=? path "/healthz"))
      (http-write-json-response conn "200 OK"
        (list->hash-table '(("status" . "ok") ("role" . "cluster-router-epp") ("cache_engine" . "emmu-cache")))))
     ((and (string=? method "GET") (string=? path "/readyz"))
      (let-values (((policy _pver) (cluster-router-policy-snapshot r)))
        (let ((probes (cluster-router-probe-all-backends r policy (%epp-default-model-id "") "" "" (.@ r admin-token))))
          (let-values (((h _s) (cluster-router-update-health-snapshot! r probes)))
            (http-write-json-response conn (if (>= h 1) "200 OK" "503 Service Unavailable")
              (list->hash-table `(("ready" . ,(>= h 1)) ("healthy_backends" . ,h) ("cache_engine" . "emmu-cache"))))))))
     ((and (string=? method "GET") (string=? path "/metrics"))
      (http-write-text-response conn "200 OK" "text/plain; version=0.0.4" (cluster-router-format-metrics r)))
     ((and (string=? method "GET") (string=? path "/v1/cluster/policy"))
      (let-values (((policy pver) (cluster-router-policy-snapshot r)))
        (http-write-json-response conn "200 OK"
          (list->hash-table `(("ok" . #t) ("policy_version" . ,pver)
                              ("policy" . ,(cluster-router-policy->json policy)))))))
     ((and (string=? method "GET") (string=? path "/v1/cluster/interface"))
      (cluster-state-snapshot-handle-interface! r conn bearer))
     ((and (string=? method "GET") (string=? path "/admin/cluster/nodes"))
      (%handle-admin-nodes! r conn bearer))
     ((and (string=? method "POST") (string=? path "/admin/cluster/reload-policy"))
      (%handle-admin-reload-policy! r conn body bearer))
     ((cluster-membership-try-http-route! r conn method path body bearer
        adm? cluster-router-probe-all-backends cluster-router-update-health-snapshot!)
      #t)
     ((cluster-health-rebalance-try-http-route! r conn method path body bearer
        adm? cluster-router-probe-all-backends cluster-router-update-health-snapshot!)
      #t)
     ((cluster-traffic-governance-try-http-route! r conn method path body bearer adm?)
      #t)
     ((cluster-rollout-orchestrator-try-http-route! r conn method path body bearer
        adm? cluster-router-probe-all-backends cluster-router-update-health-snapshot!)
      #t)
     ((cluster-state-snapshot-try-http-route! r conn method path body bearer adm?)
      #t)
     ((and (string=? method "POST") (string=? path "/v1/responses"))
      (%handle-responses-post! r conn req body bearer))
     ((and (or (string=? method "GET") (string=? method "DELETE"))
           (%epp-prefix-item-match? "/v1/responses/" path))
      (%handle-responses-item! r conn method (substring path 14 (string-length path)) bearer))
     ((and (string=? method "GET")
           (or (string=? path "/v1/protocols")
               (%epp-prefix-item-match? "/v1/protocols/" path)
               (string=? path "/get_server_info")))
      (%handle-proxy-passthrough! r conn method path bearer))
     (else
      (http-write-json-response conn "404 Not Found"
        (list->hash-table `(("ok" . #f) ("error" . "route_not_found") ("path" . ,path))))))))

(def (%cluster-router-handle-native-http! r native-req native-resp)
  (cluster-router-enter-handler! r)
  (dynamic-wind
    (lambda () #t)
    (lambda ()
      (with-exception-catcher %cluster-router-epp-http-record-fault-false!
        (lambda ()
          (let* ((sink   (make-mesh-http-response-sink native-resp))
                 (method (host-http-request-method native-req))
                 (target (host-http-request-target native-req))
                 (rl     (string-append method " " target " HTTP/1.1"))
                 (mp     (router-parse-req-method-path rl))
                 (path   (cdr mp))
                 (auth   (host-http-request-header native-req "Authorization" ""))
                 (bearer (and (fx> (string-length auth) 0) (http-parse-bearer-auth auth)))
                 (body   (if (or (string=? method "GET") (string=? method "HEAD"))
                           ""
                           (host-http-request-read-body-utf8 native-req)))
                 (hfn    (lambda (nm def) (host-http-request-header native-req nm def)))
                 (req    (list rl body bearer hfn)))
            (%cluster-router-dispatch-parsed! r sink req method path body bearer)))))
    (lambda ()
      (cluster-router-leave-handler! r))))

(def (cluster-router-handle-client! r conn)
  (cluster-router-enter-handler! r)
  (dynamic-wind
    (lambda () #t)
    (lambda ()
      (with-exception-catcher %cluster-router-epp-http-record-fault-false!
        (lambda ()
          (let ((req (http-read-request conn)))
            (when req
              (let* ((rl     (car req))
                     (body   (cadr req))
                     (bearer (http-req-bearer-token req))
                     (mp     (router-parse-req-method-path rl))
                     (method (car mp))
                     (path   (cdr mp)))
                (%cluster-router-dispatch-parsed! r conn req method path body bearer)))))))
    (lambda ()
      (cluster-router-leave-handler! r)
      (with-exception-catcher %cluster-router-epp-http-record-fault-false! (lambda () (host-port-close! conn))))))

;; Exact-once CAS-guarded start backed natively by Gerbil `:std/net/http/server` (`HostHttpServerCap.`).
(def (cluster-router-start! r)
  (if (not (cluster-router-try-begin-start! r))
    r
    (let ((httpd-box (make-atomic-box #f)))
      (with-exception-catcher
        (lambda (e)
          (let ((httpd (atomic-box-ref httpd-box)))
            (when httpd
              (with-exception-catcher %cluster-router-epp-http-record-fault-false! (lambda () (host-http-server-stop! httpd)))))
          (atomic-box-set! (.@ r srv-port-box) #f)
          (atomic-box-set! (.@ r running-box) #f (memory-order release))
          (cluster-router-abort-start! r)
          (raise e))
        (lambda ()
          (let* ((host  (.@ r host))
                 (port  (.@ r port))
                 (addr  (if (or (string=? host "127.0.0.1") (string=? host "localhost"))
                          (host-transport-inet-address host-transport-localhost4 port)
                          (host-transport-string->address (string-append host ":" (number->string port)))))
                 (mux   (host-http-server-make-dynamic-mux
                          (lambda (native-req native-resp)
                            (%cluster-router-handle-native-http! r native-req native-resp))))
                 (httpd (host-http-server-start!
                          mux: mux
                          listen: (list addr)
                          max-connections: 512
                          request-timeout-s: 30
                          response-timeout-s: 300)))
            (atomic-box-set! httpd-box httpd)
            (cluster-state-snapshot-on-start! r)
            (atomic-box-set! (.@ r srv-port-box) httpd)
            (atomic-box-set! (.@ r running-box) #t (memory-order release))
            (atomic-box-set! (.@ r srv-thread-box) #f (memory-order release))
            (cluster-router-finish-start! r)
            (cluster-health-watch-start! r)
            r))))))

;; Exact-once CAS-guarded stop: cleanly stops Gerbil `:std/net/http/server` (`0` leaked listeners).
(def (cluster-router-stop! r)
  (if (not (cluster-router-try-begin-stop! r))
    #t
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (atomic-box-set! (.@ r running-box) #f (memory-order release))
        (with-exception-catcher %cluster-router-epp-http-record-fault-false! (lambda () (cluster-health-watch-stop! r)))
        (with-exception-catcher %cluster-router-epp-http-record-fault-false! (lambda () (cluster-state-snapshot-on-stop! r)))
        (let ((httpd (atomic-box-take! (.@ r srv-port-box))))
          (when httpd
            (with-exception-catcher %cluster-router-epp-http-record-fault-false! (lambda () (host-http-server-stop! httpd)))))
        (atomic-box-set! (.@ r srv-thread-box) #f (memory-order release))
        #t)
      (lambda ()
        (cluster-router-finish-stop! r)))))
