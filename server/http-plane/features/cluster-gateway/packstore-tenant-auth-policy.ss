;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Multi-Tenant Authentication & Zero-Downtime Policy
;;; Hot-Reload Governance — Bearer Token / Tenant-Domain Auth Gate
;;; (`--tenant-policy-file PATH`, `HTTP 401`/`403` fail-closed), Async-Signal-Safe
;;; `SIGHUP` & Admin HTTP (`POST /v1/8d/admin/reload-policy`) Atomic Policy Hot
;;; Reload (`HTTP 409` fail-closed preservation on invalid JSON) & Dynamic
;;; Per-Tenant Quota Override (`server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy.ss`,
;;; `REQ-IDWR-90`, 257-Mutant / 37th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

(export MeshPackstoreTenantAuthPolicy.
        tenant-auth-install-sighup-handler!
        tenant-auth-raise-sighup!
        tenant-auth-policy-load-file!
        tenant-auth-poll-sighup-reload!
        tenant-auth-authorize-request!
        tenant-auth-try-http-route!
        packstore-tenant-auth-reload-contract-admitted?
        packstore-tenant-auth-policy-fault-count reset-packstore-tenant-auth-policy-fault-count!)

(import (only-in :clan/poo/object .def .o .@)
        :std/encoding/json
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/tenant-health
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-file-exists?)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(def *packstore-tenant-auth-policy-fault-count* (make-atomic-fxbox 0))
(def (packstore-tenant-auth-policy-fault-count) (atomic-fxbox-ref *packstore-tenant-auth-policy-fault-count* (memory-order acquire)))
(def (reset-packstore-tenant-auth-policy-fault-count!) (atomic-fxbox-set! *packstore-tenant-auth-policy-fault-count* 0 (memory-order release)) (void))
(def (%packstore-tenant-auth-policy-record-fault-false! _e) (atomic-fxbox-fetch-add! *packstore-tenant-auth-policy-fault-count* 1 (memory-order relaxed)) #f)

(.def (MeshPackstoreTenantAuthPolicy. self)
  cache-engine: 'emmu-cache
  role:         'packstore-tenant-auth-policy-governance)

(def %policy-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%read-file-string path)
  (with-exception-catcher %packstore-tenant-auth-policy-record-fault-false!
    (lambda ()
      (and (string? path)
           (> (string-length path) 0)
           (host-storage-file-exists? path)
           (host-storage-call-with-input-file path
             (lambda (p)
               (let ((out (open-output-string)))
                 (let lp ()
                   (let ((c (read-char p)))
                     (unless (eof-object? c)
                       (write-char c out)
                       (lp))))
                 (get-output-string out))))))))

;; Strict positive unique exact integer domain list (`1 <= d <= u32max`, zero duplicates; ADR-0181).
(def (%valid-domain-list? xs)
  (and (pair? xs)
       (let ((seen (make-hash-table)))
         (let lp ((cur xs))
           (cond ((null? cur) #t)
                 ((and (pair? cur)
                       (integer? (car cur))
                       (exact? (car cur))
                       (>= (car cur) 1)
                       (<= (car cur) #xFFFFFFFF)
                       (not (hash-get seen (car cur))))
                  (hash-put! seen (car cur) #t)
                  (lp (cdr cur)))
                 (else #f))))))

(def (%exact-nonneg-int-opt raw default-val)
  (cond ((not raw) default-val)
        ((and (integer? raw) (exact? raw) (>= raw 0) (<= raw #x7FFFFFFF)) raw)
        (else #f)))

(def (%parse-and-validate-policy-json raw cur-ver)
  (with-exception-catcher %packstore-tenant-auth-policy-record-fault-false!
    (lambda ()
      (let ((obj (and (string? raw)
                      (> (string-length raw) 0)
                      (string->json raw %policy-json-opts))))
        (if (not (hash-table? obj))
          #f
          (let* ((admin-tok (hash-get obj "admin_token"))
                 (raw-toks  (hash-get obj "tokens"))
                 (raw-ver   (hash-get obj "version"))
                 (raw-defq  (hash-get obj "default_max_clusters_per_tenant"))
                 (ver       (cond ((not raw-ver) (+ cur-ver 1))
                                  ((and (integer? raw-ver) (exact? raw-ver) (>= raw-ver 1) (<= raw-ver #x7FFFFFFF))
                                   raw-ver)
                                  (else #f)))
                 (defq      (%exact-nonneg-int-opt raw-defq 0)))
            (if (not (and (string? admin-tok) (> (string-length admin-tok) 0)
                          (hash-table? raw-toks) (> (hash-length raw-toks) 0)
                          ver defq))
              #f
              (let ((norm  (make-hash-table))
                    (specs '())
                    (ok?   (make-atomic-box #t)))
                (hash-for-each
                  (lambda (tok-str entry)
                    (if (not (and (string? tok-str) (> (string-length tok-str) 0)
                                  (hash-table? entry)))
                      (atomic-box-set! ok? #f)
                      (let* ((doms (hash-get entry "allowed_domains"))
                             (mqv  (%exact-nonneg-int-opt (hash-get entry "max_clusters_per_tenant") 0))
                             (rpmv (%exact-nonneg-int-opt (hash-get entry "max_requests_per_min") 0))
                             (bstv (%exact-nonneg-int-opt (hash-get entry "burst") 0))
                             (miv  (%exact-nonneg-int-opt (hash-get entry "max_inflight") 0)))
                        (if (and (%valid-domain-list? doms) mqv rpmv bstv miv)
                          (begin
                            (set! specs (cons (list tok-str doms mqv rpmv bstv miv) specs))
                            (hash-put! norm tok-str
                              `((allowed-domains         . ,doms)
                                (max-clusters-per-tenant . ,mqv)
                                (max-requests-per-min    . ,rpmv)
                                (burst                   . ,bstv)
                                (max-inflight            . ,miv))))
                          (atomic-box-set! ok? #f)))))
                  raw-toks)
                ;; Stratified `:gerbil-ascent` RBAC consistency gate (ADR-0181, REQ-JPROTO-101):
                ;; rejects admin/tenant token collisions, non-positive/duplicate domains, or bad quotas.
                (let ((ascent-ok?
                        (and (atomic-box-ref ok?)
                             (let ((ev (ascent-verify-tenant-auth-policy admin-tok ver defq specs)))
                               (and (pair? ev) (cdr (assoc 'admitted ev)) #t)))))
                  (if ascent-ok?
                    `((version              . ,ver)
                      (explicit-version?    . ,(if raw-ver #t #f))
                      (admin-token          . ,admin-tok)
                      (default-max-clusters . ,defq)
                      (tokens               . ,norm)
                      (token-count          . ,(hash-length norm)))
                    #f))))))))))

(def (tenant-auth-install-sighup-handler!)
  (= (c-kont-idwr-signal-install-reload-handler) 1))

;; POSIX SIGHUP = 1 on macOS/Darwin and Linux.
(def (tenant-auth-raise-sighup!)
  (= (c-kont-idwr-signal-raise-self 1) 1))

(def (tenant-auth-policy-load-file! gw path source: (p-src 'init))
  (let* ((lc      (.@ gw lifecycle))
         (mtx     (.@ lc mtx))
         (raw     (%read-file-string path))
         (cur-ver (atomic-box-ref (.@ lc auth-policy-version-box)))
         (parsed  (and raw (%parse-and-validate-policy-json raw cur-ver)))
         (expl?    (and parsed (let ((p (assoc 'explicit-version? parsed))) (and p (cdr p)))))
         (auto?    (and parsed (not expl?)))
         (cand-ver (and parsed (cdr (assoc 'version parsed))))
         (res      (mesh-monotonic-policy-commit!
                     mtx
                     (.@ lc auth-policy-version-box)
                     cand-ver
                     (lambda (live-ver)
                       (let* ((new-ver   (if expl? cand-ver (+ live-ver 1)))
                              (committed (if expl?
                                           parsed
                                           (cons (cons 'version new-ver) (cdr parsed)))))
                         (atomic-box-set! (.@ lc auth-policy-box) committed)
                         (atomic-box-set! (.@ lc auth-policy-path-box) path)
                         (atomic-box-update! (.@ lc auth-policy-version-box) (lambda (c) (max (+ c 1) new-ver)))
                         (when (or (eq? p-src 'http) (eq? p-src 'sighup))
                           (atomic-box-update! (.@ lc auth-policy-reloads-box) (lambda (cur) (+ cur 1))))
                         (when (eq? p-src 'sighup)
                           (atomic-box-update! (.@ lc auth-policy-sighup-box) (lambda (cur) (+ cur 1))))
                         `((ok             . #t)
                           (status         . 200)
                           (policy-version . ,new-ver)
                           (token-count    . ,(cdr (assoc 'token-count committed)))
                           (reloads        . ,(atomic-box-ref (.@ lc auth-policy-reloads-box)))
                           (sighup-reloads . ,(atomic-box-ref (.@ lc auth-policy-sighup-box)))
                           (reload-rejects . ,(atomic-box-ref (.@ lc auth-policy-rejects-box)))
                           (source         . ,p-src))))
                     (lambda (live-ver)
                       (atomic-box-update! (.@ lc auth-policy-rejects-box) (lambda (cur) (+ cur 1)))
                       `((ok             . #f)
                         (status         . 409)
                         (error          . ,(if parsed "policy_version_rollback_rejected" "policy_reload_invalid"))
                         (policy-version . ,live-ver)
                         (policy-active  . ,(if (atomic-box-ref (.@ lc auth-policy-box)) 1 0))
                         (reloads        . ,(atomic-box-ref (.@ lc auth-policy-reloads-box)))
                         (reload-rejects . ,(atomic-box-ref (.@ lc auth-policy-rejects-box)))))
                     auto-advance?: auto?)))
    (when (or (eq? p-src 'http) (eq? p-src 'sighup))
      (let ((ok? (cdr (assoc 'ok res)))
            (rt  (if (eq? p-src 'sighup) "SIGHUP /v1/8d/admin/reload-policy"
                     "POST /v1/8d/admin/reload-policy")))
        (audit-trail-record-event! gw
          (if ok? "policy_reload_ok" "policy_reload_409")
          (if ok? 200 409) rt (if (eq? p-src 'sighup) "sighup-signal" "admin-http") 0
          (if ok? (symbol->string p-src) "policy_reload_invalid"))))
    res))

(def (tenant-auth-poll-sighup-reload! gw)
  (if (= (c-kont-idwr-signal-reload-consume) 1)
    (let ((path (atomic-box-ref (.@ (.@ gw lifecycle) auth-policy-path-box))))
      (if path
        (tenant-auth-policy-load-file! gw path source: 'sighup)
        #f))
    #f))

(def (%inc-box-locked! lc box-sym)
  (mesh-with-owned-lock (.@ lc mtx)
    (lambda ()
      (let ((b (case box-sym
                 ((auth-401) (.@ lc auth-401-box))
                 (else       (.@ lc auth-403-box)))))
        (atomic-box-update! b (lambda (cur) (+ cur 1)))))))

;; Delegate HTTP-supplied `policy_path` traversal check to shared `cluster-safe-fs-path?` (`F23` / ADR-0181).
(def (%safe-http-policy-path? p)
  (cluster-safe-fs-path? p))

(def (tenant-auth-authorize-request! gw rl obj bearer-tok)
  (tenant-auth-poll-sighup-reload! gw)
  (if (not (http-rl-valid-target? rl))
    `((ok . #f) (status . 400) (error . "invalid_request_target"))
    (let* ((lc       (.@ gw lifecycle))
           (pol      (atomic-box-ref (.@ lc auth-policy-box)))
           (global-q (atomic-box-ref (.@ lc max-clusters-per-tenant-box))))
      (if (not pol)
        `((ok . #t) (effective-quota . ,global-q) (auth-active . #f)
          (is-admin . #t) (max-inflight . 0) (tenant-domain . 1001))
        (let* ((admin-tok (cdr (assoc 'admin-token pol)))
               (tokens    (cdr (assoc 'tokens pol)))
               (def-q     (cdr (assoc 'default-max-clusters pol)))
               (admin-rt? (or (http-rl-prefix? rl "POST"   "/v1/8d/admin/")
                              (http-rl-prefix? rl "GET"    "/v1/8d/admin/")
                              (http-rl-prefix? rl "PUT"    "/v1/8d/admin/")
                              (http-rl-prefix? rl "DELETE" "/v1/8d/admin/")
                              (http-rl-prefix? rl "POST"   "/admin/")
                              (http-rl-prefix? rl "GET"    "/admin/")
                              (http-rl-prefix? rl "PUT"    "/admin/")
                              (http-rl-prefix? rl "DELETE" "/admin/")
                              (http-rl-match?  rl "POST"   "/sleep")
                              (http-rl-match?  rl "POST"   "/wake_up")
                              (http-rl-match?  rl "POST"   "/reset_prefix_cache")
                              (http-rl-match?  rl "POST"   "/flush_cache")
                              (http-rl-match?  rl "POST"   "/v1/cluster/state/export")
                              (http-rl-match?  rl "POST"   "/v1/cluster/state/import")
                              (http-rl-match?  rl "POST"   "/v1/cluster/state/evict")
                              (http-rl-match?  rl "GET"    "/v1/cluster/state/inventory")
                              (http-rl-match?  rl "POST"   "/v1/mesh/emmu/paged-bank/checkpoint")
                              (http-rl-match?  rl "POST"   "/v1/mesh/emmu/paged-bank/rehydrate"))))
        (cond
         ((or (not (string? bearer-tok)) (= (string-length bearer-tok) 0))
          (%inc-box-locked! lc 'auth-401)
          (audit-trail-record-event! gw "auth_401" 401 rl bearer-tok 0 "missing_bearer_token")
          `((ok . #f) (status . 401) (error . "unauthorized_bearer_token")))
         (admin-rt?
          (cond
           ((string=? bearer-tok admin-tok)
            `((ok . #t) (effective-quota . ,global-q) (is-admin . #t)
              (max-inflight . 0) (tenant-domain . 1001)))
           ((hash-get tokens bearer-tok)
            (%inc-box-locked! lc 'auth-403)
            (audit-trail-record-event! gw "auth_403" 403 rl bearer-tok 0 "admin_token_required")
            `((ok . #f) (status . 403) (error . "admin_token_required")))
           (else
            (%inc-box-locked! lc 'auth-401)
            (audit-trail-record-event! gw "auth_401" 401 rl bearer-tok 0 "invalid_admin_token")
            `((ok . #f) (status . 401) (error . "unauthorized_bearer_token")))))
         ((string=? bearer-tok admin-tok)
          `((ok . #t) (effective-quota . ,global-q) (is-admin . #t)
            (max-inflight . 0) (tenant-domain . 1001)))
         (else
          (let ((tentry (hash-get tokens bearer-tok)))
            (if (not tentry)
              (begin
                (%inc-box-locked! lc 'auth-401)
                (audit-trail-record-event! gw "auth_401" 401 rl bearer-tok 0 "unknown_bearer_token")
                `((ok . #f) (status . 401) (error . "unauthorized_bearer_token")))
              (let* ((allowed (cdr (assoc 'allowed-domains tentry)))
                     (has-dom (hash-key? obj "tenant_domain"))
                     (scoped? (or has-dom (http-rl-prefix? rl "POST" "/")))
                     (dom     (if has-dom
                                (http-json-extract-valid-tenant obj)
                                (car allowed)))
                     (tq      (cdr (assoc 'max-clusters-per-tenant tentry)))
                     (rpm     (cdr (assoc 'max-requests-per-min tentry)))
                     (burst   (cdr (assoc 'burst tentry)))
                     (mi      (let ((p (assoc 'max-inflight tentry))) (if p (cdr p) 0)))
                     (eff-q   (cond ((> tq 0) tq)
                                    ((> def-q 0) def-q)
                                    (else global-q))))
                (if (or (and has-dom (not dom))
                        (and scoped? (not (member dom allowed))))
                  (begin
                    (%inc-box-locked! lc 'auth-403)
                    (audit-trail-record-event! gw "auth_403" 403 rl bearer-tok (or dom 0)
                      (if dom "tenant_domain_forbidden" "invalid_tenant_domain"))
                    `((ok . #f) (status . 403)
                      (error . ,(if dom "tenant_domain_forbidden" "invalid_tenant_domain"))
                      (tenant-domain . ,(or dom 0))))
                  (let ((rl-res (ratelimit-check-token! gw bearer-tok rpm burst)))
                    (if (cdr (assoc 'ok rl-res))
                      `((ok . #t) (effective-quota . ,eff-q) (is-admin . #f)
                        (max-inflight . ,mi) (tenant-domain . ,dom)
                        (bearer-token . ,bearer-tok))
                      (begin
                        (audit-trail-record-event! gw "rate_429" 429 rl bearer-tok dom "tenant_rate_limit_exceeded")
                        (append rl-res `((tenant-domain . ,dom)))))))))))))))))

(def (tenant-auth-try-http-route! gw rl body)
  (cond
   ((or (http-rl-match? rl "POST" "/admin/reload-policy")
        (http-rl-match? rl "POST" "/v1/8d/admin/reload-policy"))
    (let* ((lc   (.@ gw lifecycle))
           (obj  (http-json-parse body))
           (parg (http-json-extract-str obj "policy_path" ""))
           (has-p (> (string-length parg) 0))
           (path (if has-p parg (atomic-box-ref (.@ lc auth-policy-path-box)))))
      (if (and has-p (not (%safe-http-policy-path? parg)))
        (cons "409 Conflict"
              (list->hash-table
                `(("ok"             . #f)
                  ("error"          . "policy_path_traversal_rejected")
                  ("cache_engine"   . "emmu-cache")
                  ("policy_version" . ,(atomic-box-ref (.@ lc auth-policy-version-box))))))
        (let* ((res  (tenant-auth-policy-load-file! gw path source: 'http))
               (ok?  (cdr (assoc 'ok res))))
          (if ok?
            (cons "200 OK"
                  (list->hash-table
                    `(("ok"             . #t)
                      ("cache_engine"   . "emmu-cache")
                      ("policy_version" . ,(cdr (assoc 'policy-version res)))
                      ("token_count"    . ,(cdr (assoc 'token-count res)))
                      ("reloads"        . ,(cdr (assoc 'reloads res)))
                      ("sighup_reloads" . ,(cdr (assoc 'sighup-reloads res)))
                      ("reload_rejects" . ,(cdr (assoc 'reload-rejects res))))))
            (cons "409 Conflict"
                  (list->hash-table
                    `(("ok"             . #f)
                      ("error"          . ,(cdr (assoc 'error res)))
                      ("cache_engine"   . "emmu-cache")
                      ("policy_version" . ,(cdr (assoc 'policy-version res)))
                      ("policy_active"  . ,(cdr (assoc 'policy-active res)))
                      ("reload_rejects" . ,(cdr (assoc 'reload-rejects res)))))))))))
   (else #f)))

(def (packstore-tenant-auth-reload-contract-admitted?
      native-only planes-disjoint miss-401 bad-401 cross-403 valid-200 nonadm-403
      crashes deadlocks sighups http-reloads inv-409 prev-ok q-raised-200 rev-401
      surv-rec rec-sys disk-gguf cli-ok
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint miss-401 bad-401 cross-403 valid-200 nonadm-403
                      crashes deadlocks sighups http-reloads inv-409 prev-ok q-raised-200 rev-401
                      surv-rec rec-sys disk-gguf cli-ok
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-packstore-tenant-auth-reload-admitted v) 1)))
