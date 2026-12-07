;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: JSON-Proto-Driven Multi-Node Distributed EMMU Cluster
;;; Router / Kubernetes GIE EPP Coordinator
;;; (`server/idwr-mesh/cluster-router-epp.ss`, `REQ-IDWR-95`,
;;; 272-Mutant / 42nd SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

(export ClusterRouterPolicyContract
        ClusterRouterPolicyBase.
        ClusterRouterEpp.
        cluster-router-policy-default
        cluster-router-policy-load-file
        cluster-router-policy-load-datum
        cluster-router-policy->json
        make-cluster-router-epp
        cluster-router-start!
        cluster-router-stop!
        cluster-router-reload-policy!
        cluster-router-stats-alist
        cluster-router-epp-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref)
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-proto proto-prefix-item-match?)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-protocol
        :tao3k/kontinuum/server/idwr-mesh/cluster-membership-drain
        :tao3k/kontinuum/server/idwr-mesh/cluster-health-rebalance
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance
        :tao3k/kontinuum/server/idwr-mesh/cluster-rollout-orchestrator
        :tao3k/kontinuum/server/idwr-mesh/cluster-state-snapshot)

(.def (ClusterRouterEpp. self)
  cache-engine: 'emmu-cache
  role:         'multi-node-epp-cluster-router)

(def (%bump! r box-slot delta)
  (let ((mtx (.@ r mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (let ((b (.ref r box-slot)))
          (set-box! b (+ (unbox b) delta))))
      (lambda () (mutex-unlock! mtx)))))

(def (%owner-key bearer-tok resp-id)
  (string-append (if (string? bearer-tok) bearer-tok "") "::" resp-id))

(def (%record-owner! r bearer-tok resp-id bidx)
  (when (and (string? resp-id) (> (string-length resp-id) 0))
    (let ((mtx (.@ r mtx))
          (k   (%owner-key bearer-tok resp-id)))
      (dynamic-wind
        (lambda () (mutex-lock! mtx))
        (lambda () (hash-put! (.@ r owner-map) k bidx))
        (lambda () (mutex-unlock! mtx))))))

(def (%lookup-owner r bearer-tok resp-id)
  (if (and (string? resp-id) (> (string-length resp-id) 0))
    (let ((mtx (.@ r mtx))
          (k   (%owner-key bearer-tok resp-id)))
      (dynamic-wind
        (lambda () (mutex-lock! mtx))
        (lambda () (hash-get (.@ r owner-map) k))
        (lambda () (mutex-unlock! mtx))))
    #f))

(def (%forget-owner! r bearer-tok resp-id)
  (when (and (string? resp-id) (> (string-length resp-id) 0))
    (let ((mtx (.@ r mtx))
          (k   (%owner-key bearer-tok resp-id)))
      (dynamic-wind
        (lambda () (mutex-lock! mtx))
        (lambda () (hash-remove! (.@ r owner-map) k))
        (lambda () (mutex-unlock! mtx))))))

(def (%next-rr-cursor! r)
  (let ((mtx (.@ r mtx))
        (nb  (max 1 (length (cluster-router-backends r)))))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (let* ((cur (unbox (.@ r rr-cursor-box)))
               (nxt (modulo (+ cur 1) nb)))
          (set-box! (.@ r rr-cursor-box) nxt)
          cur))
      (lambda () (mutex-unlock! mtx)))))

(def (%peek-rr-cursor r)
  (let ((mtx (.@ r mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda () (unbox (.@ r rr-cursor-box)))
      (lambda () (mutex-unlock! mtx)))))

(def (%probe-all-backends r policy model prev-id cache-key bearer-tok)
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

(def (%score-probe policy pr)
  (let* ((loc    (router-aref pr 'locality "cold_miss"))
         (inf    (router-aref pr 'inflight 0))
         (w-same (.ref policy 'same-model-weight))
         (w-xm   (.ref policy 'spectral-bridge-weight))
         (pen    (.ref policy 'inflight-penalty))
         (base   (cond ((string=? loc "hot_emmu_resident") w-same)
                       ((string=? loc "cross_model_spectral_bridge") w-xm)
                       (else 0.0))))
    (- base (* inf pen))))

(def (%sort-candidates cands policy rr-cur n-back)
  (let ((better?
          (lambda (a b)
            (let ((sa (%score-probe policy a))
                  (sb (%score-probe policy b)))
              (cond ((> sa sb) #t)
                    ((< sa sb) #f)
                    (else
                     (< (modulo (- (router-aref a 'idx 0) rr-cur) n-back)
                        (modulo (- (router-aref b 'idx 0) rr-cur) n-back))))))))
    (let lp ((xs cands) (sorted '()))
      (if (null? xs)
        sorted
        (lp (cdr xs)
            (let ins ((item (car xs)) (ys sorted))
              (cond ((null? ys) (list item))
                    ((better? item (car ys)) (cons item ys))
                    (else (cons (car ys) (ins item (cdr ys)))))))))))

(def (%update-health-snapshot! r probes)
  (let ((healthy 0) (sleeping 0))
    (for-each (lambda (pr)
                (when (router-aref pr 'healthy #f) (set! healthy (+ healthy 1)))
                (when (router-aref pr 'sleeping #f) (set! sleeping (+ sleeping 1))))
              probes)
    (let ((mtx (.@ r mtx)))
      (dynamic-wind
        (lambda () (mutex-lock! mtx))
        (lambda ()
          (set-box! (.@ r last-healthy-box) healthy)
          (set-box! (.@ r last-sleeping-box) sleeping))
        (lambda () (mutex-unlock! mtx))))))

(def (%try-migrate-sleeping-state! r hproto src-pr dst-pr prev-id bearer-tok)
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
        (%bump! r 'state-migration-failures-box 1)
        '((ok . #f)))
      (let* ((exp-obj (http-json-parse (router-aref exp-res 'body "")))
             (env     (hash-get exp-obj "envelope"))
             (seal    (http-json-extract-str exp-obj "envelope_sha256" "")))
        (if (not (hash-table? env))
          (begin
            (%bump! r 'state-migration-failures-box 1)
            '((ok . #f)))
          (let* ((imp-req (http-json-encode (list->hash-table `(("envelope" . ,env)))))
                 (imp-res (router-backend-http-request dst-b "POST" imp-ep imp-req adm-tok)))
            (if (and (router-aref imp-res 'ok #f) (= (router-aref imp-res 'status 502) 200))
              (begin
                (%record-owner! r bearer-tok prev-id dst-idx)
                (%bump! r 'state-migrations-box 1)
                `((ok . #t) (source-node-id . ,src-nid) (envelope-sha256 . ,seal)))
              (begin
                (%bump! r 'state-migration-failures-box 1)
                '((ok . #f))))))))))

(def (%proxy-sse-request! r policy conn backend node-id body bearer-tok failover? decision extra-mig-hdrs)
  (with-exception-catcher
    (lambda (_e) `((ok . #f) (status . 502) (streamed . #f)))
    (lambda ()
      (let* ((host    (router-aref backend 'host "127.0.0.1"))
             (port    (router-aref backend 'port 80))
             (bidx    (router-aref backend 'idx 0))
             (fwd-tok (if (.ref policy 'forward-auth-header) bearer-tok #f))
             (p       (open-tcp-client (list server-address: host port-number: port char-encoding: 'UTF-8)))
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
                        (begin
                          (display (string-append "HTTP/1.1 " st-str "\r\n"
                                                  "Content-Type: text/event-stream\r\n"
                                                  "Cache-Control: no-cache\r\n")
                                   conn)
                          (for-each (lambda (h)
                                      (display (string-append (car h) ": " (cdr h) "\r\n") conn))
                                    extra)
                          (display "Connection: close\r\n\r\n" conn)
                          (force-output conn)
                          (let ((deltas 0) (done-ok? #f))
                            (let lp ()
                              (let ((ln (read-line p)))
                                (unless (eof-object? ln)
                                  (let ((cl (router-strip-cr ln)))
                                    (when (http-str-find-sub cl "response.output_text.delta" 0)
                                      (set! deltas (+ deltas 1)))
                                    (when (string=? cl "data: [DONE]")
                                      (set! done-ok? #t))
                                    (when (and (> (string-length cl) 6)
                                               (string=? (substring cl 0 6) "data: ")
                                               (not (string=? cl "data: [DONE]")))
                                      (let* ((ev   (http-json-parse (substring cl 6 (string-length cl))))
                                             (robj (hash-get ev "response"))
                                             (rid  (and (hash-table? robj) (hash-get robj "id"))))
                                        (when (string? rid) (%record-owner! r bearer-tok rid bidx))))
                                    (display (string-append cl "\n") conn)
                                    (force-output conn))
                                  (lp))))
                            (%bump! r 'sse-streams-box 1)
                            (%bump! r 'sse-deltas-box deltas)
                            (when done-ok? (%bump! r 'sse-done-box 1))
                            `((ok . #t) (status . ,code) (streamed . #t))))
                        (let ((bbody (router-read-all-string p)))
                          (when (= code 200)
                            (let* ((j (http-json-parse bbody)) (rid (hash-get j "id")))
                              (when (string? rid) (%record-owner! r bearer-tok rid bidx))))
                          (http-write-json-response conn st-str bbody extra-headers: extra)
                          `((ok . #t) (status . ,code) (streamed . #t))))))))))
          (lambda () (with-exception-catcher (lambda (_e) #f) (lambda () (close-port p)))))))))

(def (%handle-responses-post! r conn req body bearer-tok)
  (%bump! r 'requests-box 1)
  (let ((pre-inflight (cluster-traffic-governance-enter-inflight! r)))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (let* ((policy    (unbox (.@ r policy-box)))
               (obj       (http-json-parse body))
               (model     (http-json-extract-str obj "model" "qwen4-35b-a3b"))
               (prev-id   (http-json-extract-str obj "previous_response_id" ""))
               (cache-key (http-json-extract-str obj "prompt_cache_key" ""))
               (stream?   (http-json-extract-bool obj "stream" #f))
               (probes    (%probe-all-backends r policy model prev-id cache-key bearer-tok))
               (unauth?   (let lp ((xs probes))
                            (cond ((null? xs) #f)
                                  ((= (router-aref (car xs) 'status 200) 401) #t)
                                  (else (lp (cdr xs)))))))
          (%update-health-snapshot! r probes)
          (cond
           (unauth?
            (http-write-json-response conn "401 Unauthorized"
              (list->hash-table '(("ok" . #f) ("error" . "unauthorized")))))
           ((not (cluster-traffic-governance-admit-request! r conn req bearer-tok probes pre-inflight))
            #f)
           (else
            (let* ((n-back     (max 1 (length (cluster-router-backends r))))
                   (exp-own    (%lookup-owner r bearer-tok prev-id))
                   (rr-cur     (%peek-rr-cursor r))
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
                   (ranked     (%sort-candidates healthy policy pref-idx n-back)))
              (if (null? ranked)
                (http-write-json-response conn "503 Service Unavailable"
                  (list->hash-table '(("ok" . #f) ("error" . "no_healthy_backends") ("cache_engine" . "emmu-cache"))))
                (let* ((top-loc   (router-aref (car ranked) 'locality "cold_miss"))
                       (can-pair  (cluster-traffic-governance-apply-canary! r ranked top-loc prev-id))
                       (ordered   (car can-pair))
                       (lane-hdrs (cdr can-pair))
                       (_         (when (string=? top-loc "cold_miss") (%next-rr-cursor! r)))
                       (hproto    (unbox (.@ r handoff-proto-box)))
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
                                    (%try-migrate-sleeping-state! r hproto mig-src (car ordered) prev-id bearer-tok)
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
                             (decision  (cond
                                         ((> attempt 0) "failover_503_retry")
                                         (migrated? "failover_state_migrated")
                                         (pref-down? "failover_primary_sleeping")
                                         ((string=? loc "hot_emmu_resident") "hot_emmu_resident")
                                         ((string=? loc "cross_model_spectral_bridge") "cross_model_spectral_bridge")
                                         (else "cold_load_balanced")))
                             (att-hdrs  (append (if (= attempt 0) mig-hdrs '()) lane-hdrs)))
                        (if stream?
                          (let ((sr (%proxy-sse-request! r policy conn b nid body bearer-tok failover? decision att-hdrs)))
                            (if (router-aref sr 'ok #f)
                              (begin
                                (when (string=? loc "hot_emmu_resident") (%bump! r 'affinity-hits-box 1))
                                (when (string=? loc "cross_model_spectral_bridge") (%bump! r 'spectral-routes-box 1))
                                (when failover? (%bump! r 'failovers-box 1))
                                (when (and (= (router-aref sr 'status 200) 404) (> (string-length prev-id) 0))
                                  (%bump! r 'xtenant-rejects-box 1)))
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
                                    (when (string? rid) (%record-owner! r bearer-tok rid bidx))))
                                (when (and (= st 200) (string=? loc "hot_emmu_resident"))
                                  (%bump! r 'affinity-hits-box 1))
                                (when (and (= st 200) (string=? loc "cross_model_spectral_bridge"))
                                  (%bump! r 'spectral-routes-box 1))
                                (when (and (= st 200) failover?) (%bump! r 'failovers-box 1))
                                (when (and (= st 404) (> (string-length prev-id) 0))
                                  (%bump! r 'xtenant-rejects-box 1))
                                (http-write-json-response conn (router-aref res 'status-str "200 OK")
                                                          bbody extra-headers: extra)))))))))))))))
      (lambda () (cluster-traffic-governance-leave-inflight! r)))))

(def (%handle-responses-item! r conn method resp-id bearer-tok)
  (let* ((policy  (unbox (.@ r policy-box)))
         (fwd-tok (if (.ref policy 'forward-auth-header) bearer-tok #f))
         (own-idx (%lookup-owner r bearer-tok resp-id))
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
                (%forget-owner! r bearer-tok resp-id))
              (http-write-json-response conn (router-aref res 'status-str "200 OK")
                (router-aref res 'body "")
                extra-headers: `((,(.ref policy 'routed-node-header)
                                  . ,(string-append "node-" (number->string (router-aref b 'idx 0)))))))
            (lp (cdr xs))))))))

(def (%admin-authorized? r bearer-tok)
  (let ((adm (.@ r admin-token)))
    (and (string? adm) (> (string-length adm) 0)
         (string? bearer-tok) (string=? bearer-tok adm))))

(def (%handle-admin-nodes! r conn bearer-tok)
  (if (not (%admin-authorized? r bearer-tok))
    (http-write-json-response conn "403 Forbidden"
      (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
    (let* ((policy (unbox (.@ r policy-box)))
           (probes (%probe-all-backends r policy "qwen4-35b-a3b" "" "" bearer-tok)))
      (%update-health-snapshot! r probes)
      (http-write-json-response conn "200 OK"
        (list->hash-table
          `(("ok"                . #t)
            ("cache_engine"      . "emmu-cache")
            ("policy_id"         . ,(.ref policy 'policy-id))
            ("policy_version"    . ,(unbox (.@ r policy-version-box)))
            ("pool_version"      . ,(unbox (.@ r pool-version-box)))
            ("healthy_backends"  . ,(unbox (.@ r last-healthy-box)))
            ("sleeping_backends" . ,(unbox (.@ r last-sleeping-box)))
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
                             probes))))))))

(def (cluster-router-reload-policy! r path: (p #f) datum: (d #f))
  (let ((mtx (.@ r mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (with-exception-catcher
          (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
          (lambda ()
            (let* ((base (unbox (.@ r policy-box)))
                   (nxt  (cond
                          ((and (string? p) (> (string-length p) 0))
                           (cluster-router-policy-load-file p base))
                          ((hash-table? d)
                           (cluster-router-policy-load-datum d base source: "admin-http"))
                          (else (error "missing_path_or_spec"))))
                   (ver  (+ (unbox (.@ r policy-version-box)) 1)))
              (set-box! (.@ r policy-box) nxt)
              (set-box! (.@ r policy-version-box) ver)
              `((ok . #t) (status . 200)
                (policy-id . ,(.ref nxt 'policy-id))
                (policy-version . ,ver)
                (policy-json . ,(cluster-router-policy->json nxt)))))))
      (lambda () (mutex-unlock! mtx)))))

(def (%handle-admin-reload-policy! r conn body bearer-tok)
  (if (not (%admin-authorized? r bearer-tok))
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

(def (%format-epp-metrics r)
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
  (let* ((policy  (unbox (.@ r policy-box)))
         (fwd-tok (if (.ref policy 'forward-auth-header) bearer-tok #f)))
    (let lp ((xs (cluster-router-backends r)))
      (if (null? xs)
        (http-write-json-response conn "503 Service Unavailable"
          (list->hash-table '(("ok" . #f) ("error" . "no_healthy_backends"))))
        (let ((res (router-backend-http-request (car xs) method path "" fwd-tok)))
          (if (router-aref res 'ok #f)
            (http-write-json-response conn (router-aref res 'status-str "200 OK") (router-aref res 'body ""))
            (lp (cdr xs))))))))

(def (%handle-client! r conn)
  (dynamic-wind
    (lambda () #t)
    (lambda ()
      (with-exception-catcher
        (lambda (_e) #f)
        (lambda ()
          (let ((req (http-read-request conn)))
            (when req
              (let* ((rl     (car req))
                     (body   (cadr req))
                     (bearer (http-req-bearer-token req))
                     (mp     (router-parse-req-method-path rl))
                     (method (car mp))
                     (path   (cdr mp)))
                (cond
                 ((and (string=? method "GET") (string=? path "/healthz"))
                  (http-write-json-response conn "200 OK"
                    (list->hash-table '(("status" . "ok") ("role" . "cluster-router-epp") ("cache_engine" . "emmu-cache")))))
                 ((and (string=? method "GET") (string=? path "/readyz"))
                  (let* ((policy (unbox (.@ r policy-box)))
                         (probes (%probe-all-backends r policy "qwen4-35b-a3b" "" "" (.@ r admin-token)))
                         (_      (%update-health-snapshot! r probes))
                         (h      (unbox (.@ r last-healthy-box))))
                    (http-write-json-response conn (if (>= h 1) "200 OK" "503 Service Unavailable")
                      (list->hash-table `(("ready" . ,(>= h 1)) ("healthy_backends" . ,h) ("cache_engine" . "emmu-cache"))))))
                 ((and (string=? method "GET") (string=? path "/metrics"))
                  (http-write-text-response conn "200 OK" "text/plain; version=0.0.4" (%format-epp-metrics r)))
                 ((and (string=? method "GET") (string=? path "/v1/cluster/policy"))
                  (let ((policy (unbox (.@ r policy-box))))
                    (http-write-json-response conn "200 OK"
                      (list->hash-table `(("ok" . #t) ("policy_version" . ,(unbox (.@ r policy-version-box)))
                                          ("policy" . ,(cluster-router-policy->json policy)))))))
                 ((and (string=? method "GET") (string=? path "/v1/cluster/interface"))
                  (cluster-state-snapshot-handle-interface! r conn bearer))
                 ((and (string=? method "GET") (string=? path "/admin/cluster/nodes"))
                  (%handle-admin-nodes! r conn bearer))
                 ((and (string=? method "POST") (string=? path "/admin/cluster/reload-policy"))
                  (%handle-admin-reload-policy! r conn body bearer))
                 ((cluster-membership-try-http-route! r conn method path body bearer
                    (%admin-authorized? r bearer) %probe-all-backends %update-health-snapshot!)
                  #t)
                 ((cluster-health-rebalance-try-http-route! r conn method path body bearer
                    (%admin-authorized? r bearer) %probe-all-backends %update-health-snapshot!)
                  #t)
                 ((cluster-traffic-governance-try-http-route! r conn method path body bearer
                    (%admin-authorized? r bearer))
                  #t)
                 ((cluster-rollout-orchestrator-try-http-route! r conn method path body bearer
                    (%admin-authorized? r bearer) %probe-all-backends %update-health-snapshot!)
                  #t)
                 ((cluster-state-snapshot-try-http-route! r conn method path body bearer (%admin-authorized? r bearer))
                  #t)
                 ((and (string=? method "POST") (string=? path "/v1/responses"))
                  (%handle-responses-post! r conn req body bearer))
                 ((and (or (string=? method "GET") (string=? method "DELETE"))
                       (proto-prefix-item-match? "/v1/responses/" path))
                  (%handle-responses-item! r conn method (substring path 14 (string-length path)) bearer))
                 ((and (string=? method "GET")
                       (or (string=? path "/v1/protocols")
                           (proto-prefix-item-match? "/v1/protocols/" path)
                           (string=? path "/get_server_info")))
                  (%handle-proxy-passthrough! r conn method path bearer))
                 (else
                  (http-write-json-response conn "404 Not Found"
                    (list->hash-table `(("ok" . #f) ("error" . "route_not_found") ("path" . ,path))))))))))))
    (lambda () (with-exception-catcher (lambda (_e) #f) (lambda () (close-port conn))))))

(def (make-cluster-router-epp
       port:        (p-port 19590)
       host:        (p-host "127.0.0.1")
       backends:    (p-backends '())
       policy-file: (p-policy-file #f)
       admin-token: (p-admin-token #f)
       state-file:  (p-state-file #f))
  (let* ((base   (cluster-router-policy-default))
         (policy (if (and (string? p-policy-file) (> (string-length p-policy-file) 0))
                   (cluster-router-policy-load-file p-policy-file base)
                   base))
         (parsed (let lp ((xs p-backends) (i 0) (out '()))
                   (if (null? xs) (reverse out)
                     (lp (cdr xs) (+ i 1) (cons (router-parse-backend-spec (car xs) i) out))))))
    (.o host:                p-host
        port:                p-port
        backends-box:        (box parsed)
        next-bidx-box:       (box (length parsed))
        pool-version-box:    (box 1)
        membership-proto-box:  (box (cluster-membership-proto-default))
        health-rebalance-state:(make-cluster-health-rebalance-state)
        traffic-gov-state:     (make-cluster-traffic-governance-state)
        rollout-state:         (make-cluster-rollout-orchestrator-state)
        snapshot-state:        (make-cluster-state-snapshot-state p-state-file)
        draining-map:          (make-hash-table)
        drained-map:         (make-hash-table)
        evacuations-box:     (box 0)
        registrations-box:   (box 0)
        deregistrations-box: (box 0)
        admin-token:         p-admin-token
        mtx:                 (make-mutex)
        running-box:         (box #f)
        srv-port-box:        (box #f)
        srv-thread-box:      (box #f)
        policy-box:                   (box policy)
        policy-version-box:           (box 1)
        handoff-proto-box:            (box (state-handoff-proto-default))
        rr-cursor-box:                (box 0)
        owner-map:                    (make-hash-table)
        requests-box:                 (box 0)
        affinity-hits-box:            (box 0)
        spectral-routes-box:          (box 0)
        sse-streams-box:              (box 0)
        sse-deltas-box:               (box 0)
        sse-done-box:                 (box 0)
        failovers-box:                (box 0)
        xtenant-rejects-box:          (box 0)
        state-migrations-box:         (box 0)
        state-migration-failures-box: (box 0)
        last-healthy-box:             (box (length parsed))
        last-sleeping-box:            (box 0))))

(def (cluster-router-start! r)
  (let* ((srv (open-tcp-server (list port-number: (.@ r port)
                                     server-address: (.@ r host)
                                     reuse-address: #t
                                     char-encoding: 'UTF-8)))
         (th  (make-thread
                (lambda ()
                  (let lp ()
                    (when (unbox (.@ r running-box))
                      (let ((c (with-exception-catcher (lambda (_e) #f) (lambda () (read srv)))))
                        (when c
                          (thread-start! (make-thread (lambda () (%handle-client! r c))))
                          (lp)))))))))
    (cluster-state-snapshot-on-start! r)
    (set-box! (.@ r srv-port-box) srv)
    (set-box! (.@ r running-box) #t)
    (set-box! (.@ r srv-thread-box) th)
    (thread-start! th)
    (cluster-health-watch-start! r)
    r))

(def (cluster-router-stop! r)
  (set-box! (.@ r running-box) #f)
  (cluster-health-watch-stop! r)
  (cluster-state-snapshot-on-stop! r)
  (let ((srv (unbox (.@ r srv-port-box))))
    (when srv
      (with-exception-catcher (lambda (_e) #f) (lambda () (close-port srv)))
      (set-box! (.@ r srv-port-box) #f)))
  (let ((th (unbox (.@ r srv-thread-box))))
    (when th
      (with-exception-catcher (lambda (_e) #f) (lambda () (thread-join! th 1.0)))
      (set-box! (.@ r srv-thread-box) #f)))
  #t)

(def (cluster-router-stats-alist r)
  `((requests          . ,(unbox (.@ r requests-box)))
    (affinity-hits     . ,(unbox (.@ r affinity-hits-box)))
    (spectral-routes   . ,(unbox (.@ r spectral-routes-box)))
    (sse-streams       . ,(unbox (.@ r sse-streams-box)))
    (sse-deltas        . ,(unbox (.@ r sse-deltas-box)))
    (sse-done          . ,(unbox (.@ r sse-done-box)))
    (failovers         . ,(unbox (.@ r failovers-box)))
    (xtenant-rejects          . ,(unbox (.@ r xtenant-rejects-box)))
    (state-migrations         . ,(unbox (.@ r state-migrations-box)))
    (state-migration-failures . ,(unbox (.@ r state-migration-failures-box)))
    (healthy-backends         . ,(unbox (.@ r last-healthy-box)))
    (sleeping-backends        . ,(unbox (.@ r last-sleeping-box)))
    (draining-backends        . ,(cluster-router-draining-count r))
    (pool-version             . ,(unbox (.@ r pool-version-box)))
    (proactive-evacuations    . ,(unbox (.@ r evacuations-box)))
    (node-registrations       . ,(unbox (.@ r registrations-box)))
    (node-deregistrations     . ,(unbox (.@ r deregistrations-box)))
    (policy-version           . ,(unbox (.@ r policy-version-box)))
    (policy-id         . ,(.ref (unbox (.@ r policy-box)) 'policy-id))))

(def (cluster-router-epp-contract-admitted?
      native-only planes-disjoint policy-loaded policy-inherit reload-200 bad-400 nonadm-403
      healthy-init crashes deadlocks sticky-hits spectral-routes sse-routes sse-deltas sse-done
      failover-200 failover-hdr wake-hits xtenant-404 metrics-ok rec-sys
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint policy-loaded policy-inherit reload-200 bad-400 nonadm-403
                      healthy-init crashes deadlocks sticky-hits spectral-routes sse-routes sse-deltas sse-done
                      failover-200 failover-hdr wake-hits xtenant-404 metrics-ok rec-sys
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-cluster-router-epp-admitted v) 1)))
