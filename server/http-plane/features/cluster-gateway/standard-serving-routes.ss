;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   StandardServingRoutes
;;;
;;; OpenAI Responses API (`/v1/responses`), vLLM/SGLang control plane (`/sleep`,
;;; `/wake_up`, `/is_sleeping`, `/reset_prefix_cache`, `/flush_cache`,
;;; `/get_model_info`, `/get_server_info`), and `/admin/tenants` HTTP dispatch.
;;; Converged onto native `std/ops/completion-gate` (`with-completion-fifo-gate`),
;;; defense-in-depth admin authorization, and fail-closed request/ID validation.
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO C/FFI.

(export standard-protocol-try-http-route!
        standard-serving-routes-fault-count reset-standard-serving-routes-fault-count!)

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/universal-spectral-basis
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-restart-recovery
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-cloud-daemon
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-state
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :std/sync/atomic)

(def *standard-serving-routes-fault-count* (make-atomic-fxbox 0))
(def (standard-serving-routes-fault-count) (atomic-fxbox-ref *standard-serving-routes-fault-count* (memory-order acquire)))
(def (reset-standard-serving-routes-fault-count!) (atomic-fxbox-set! *standard-serving-routes-fault-count* 0 (memory-order release)) (void))
(def (%standard-serving-routes-record-fault-false! _e) (atomic-fxbox-fetch-add! *standard-serving-routes-fault-count* 1 (memory-order relaxed)) #f)

(declare (block) (standard-bindings) (extended-bindings))

(def (%require-admin-or-403 gw auth)
  (if (standard-protocol-admin-authorized? gw auth)
    #f
    (begin
      (standard-protocol-record-admin-reject! gw)
      (list "403 Forbidden"
            (standard-openai-error-hash "invalid_request_error" "admin_required"
                                        "Administrator privileges are required for this control route.")
            '()))))

(def (%handle-responses-create! gw conn rl body auth run-inference-fn telemetry-thunk)
  (or (standard-sleep-check-503! gw)
      (let* ((obj       (http-json-parse body))
             (t0        (telemetry-thunk))
             (cfg-mdls  (standard-alist-ref t0 'configured-models '()))
             (dflt-mdl  (if (and (pair? cfg-mdls) (string? (car cfg-mdls)))
                          (car cfg-mdls)
                          ""))
             (raw-model (http-json-extract-str obj "model" dflt-mdl))
             (model     (standard-canonical-model raw-model))
             (prompt    (standard-extract-response-input obj))
             (prev-id   (http-json-extract-str obj "previous_response_id" ""))
             (cache-key (http-json-extract-str obj "prompt_cache_key" ""))
             (stream?   (if (hash-key? obj "stream") (http-json-extract-bool obj "stream" #f) #f))
             (store?    (if (hash-key? obj "store") (http-json-extract-bool obj "store" #t) #t))
             (max-tok   (http-json-extract-int obj "max_output_tokens"
                          (http-json-extract-int obj "max_tokens" 6)))
             (dom       (http-resolve-tenant-domain obj auth))
             (is-admin? (standard-alist-ref auth 'is-admin #f))
             (eff-quota (standard-alist-ref auth 'effective-quota 0)))
        (let-values (((valid? reason)
                      (standard-protocol-validate-response-request obj prompt prev-id cache-key)))
          (cond
           ((not valid?)
            (standard-protocol-record-firewall-reject! gw)
            (list "400 Bad Request"
                  (standard-openai-error-hash "invalid_request_error" reason
                                              "Request payload failed bounds or identifier validation.")
                  '()))
           ((not dom)
            (list "403 Forbidden"
                  (standard-openai-error-hash "invalid_request_error" "invalid_tenant_domain"
                                              "Malformed tenant_domain field.")
                  '()))
           (else
            (let ((parent (and (fx> (string-length prev-id) 0)
                               (standard-responses-store-get gw prev-id))))
              (if (and (fx> (string-length prev-id) 0)
                       (or (not parent)
                           (not (or is-admin?
                                    (= (standard-alist-ref parent 'tenant-domain -1) dom)))))
                (list "404 Not Found"
                      (standard-openai-error-hash "invalid_request_error" "response_not_found"
                                                  "Previous response not found in tenant scope.")
                      '())
                (let* ((seq (standard-responses-next-seq! gw))
                       (rid (string-append "resp_" (gateway-node-id gw) "_" (number->string seq)))
                       (created-at (inexact->exact (floor (host-clock-now-s))))
                       (cross-model? (and parent
                                          (not (string=? (standard-model-family
                                                           (standard-alist-ref parent 'model ""))
                                                         (standard-model-family model)))))
                       (branch-idx (if (and parent (not cross-model?))
                                     (standard-responses-increment-branch! gw parent)
                                     0))
                       (sid
                         (cond
                          (cross-model? (string-append "resp-xm-" rid))
                          ((and parent (= branch-idx 0))
                           (standard-alist-ref parent 'session-id rid))
                          (parent
                           (string-append (standard-alist-ref parent 'session-id rid)
                                          "-b" (number->string (+ branch-idx 1))))
                          ((fx> (string-length cache-key) 0) cache-key)
                          (else (string-append "resp-s-" rid))))
                       (_xm (when cross-model?
                              (let ((pp (standard-alist-ref parent 'prompt-text prompt)))
                                (if (string=? (standard-model-family
                                                (standard-alist-ref parent 'model ""))
                                              "qwen")
                                  (universal-basis-transfer! gw pp prompt sid dom)
                                  (universal-basis-transfer! gw prompt pp sid dom)))))
                       (bridge (and cross-model?
                                    (string-append (standard-alist-ref parent 'model "") "->" model)))
                       (pre-cache-st (cond (cross-model? "CROSS_MODEL_TRANSFER")
                                           (parent "HIT")
                                           (else "MISS")))
                       (aff-hdrs (distributed-affinity-headers gw dom rid sid cache-key))
                       (finalize-rec!
                         (lambda (res)
                           (let* ((out-txt   (standard-alist-ref res 'text ""))
                                  (in-toks   (max 1 (quotient (+ (string-length prompt) 3) 4)))
                                  (out-toks  (max 1 (standard-alist-ref res 'n-tokens 1)))
                                  (p-recalled (> (standard-alist-ref res 'paged-recall 0) 0))
                                  (cache-st  (cond (cross-model? "CROSS_MODEL_TRANSFER")
                                                   ((or parent p-recalled) "HIT")
                                                   (else "MISS")))
                                  (c-toks    (cond (cross-model?
                                                    (max 1 (standard-alist-ref parent 'input-tokens 4)))
                                                   (parent
                                                    (max 1 (standard-alist-ref parent 'input-tokens 4)))
                                                   (p-recalled in-toks)
                                                   (else 0)))
                                  (rec `((id                   . ,rid)
                                         (model                . ,model)
                                         (session-id           . ,sid)
                                         (tenant-domain        . ,dom)
                                         (prompt-text          . ,prompt)
                                         (prompt-cache-key     . ,cache-key)
                                         (previous-response-id . ,prev-id)
                                         (output-text          . ,out-txt)
                                         (input-tokens         . ,in-toks)
                                         (output-tokens        . ,out-toks)
                                         (cached-tokens        . ,c-toks)
                                         (created-at           . ,created-at)
                                         (children-box         . ,(make-atomic-box 0))))
                                  (hdrs (append
                                          `(("X-Request-ID"   . ,rid)
                                            ("X-Cache-Status" . ,cache-st))
                                          (if bridge `(("X-Cache-Model-Bridge" . ,bridge)) '())
                                          (if (and parent (not cross-model?) (> branch-idx 0))
                                            '(("X-Branch-Fork" . "true")) '())
                                          aff-hdrs)))
                             (standard-responses-store-put! gw rid rec store? cache-st cross-model?)
                             (cons (standard-build-openai-response-hash rec) hdrs)))))
                  (if (and stream? conn)
                    (let ((sse-hdrs (append
                                      `(("X-Request-ID"   . ,rid)
                                        ("X-Cache-Status" . ,pre-cache-st))
                                      (if bridge `(("X-Cache-Model-Bridge" . ,bridge)) '())
                                      (if (and parent (not cross-model?) (> branch-idx 0))
                                        '(("X-Branch-Fork" . "true")) '())
                                      aff-hdrs)))
                      (distributed-write-responses-sse! gw conn sse-hdrs rid model prev-id created-at
                        (lambda (cb) (run-inference-fn model prompt max-tok sid dom eff-quota cb))
                        (lambda (res) (car (finalize-rec! res)))))
                    (let ((res (run-inference-fn model prompt max-tok sid dom eff-quota #f)))
                      (if (let ((okp (assoc 'ok res))) (and okp (not (cdr okp))))
                        (let ((code (standard-alist-ref res 'status 500)))
                          (list (cond ((= code 429) "429 Too Many Requests")
                                      ((= code 403) "403 Forbidden")
                                      (else "400 Bad Request"))
                                (standard-openai-error-hash
                                  "invalid_request_error"
                                  (standard-alist-ref res 'error "inference_failed")
                                  (standard-alist-ref res 'error "inference_failed"))
                                '()))
                        (let ((fin (finalize-rec! res)))
                          (list "200 OK" (car fin) (cdr fin)))))))))))))))

(def (%handle-responses-item! gw method rid auth)
  (if (not (standard-protocol-valid-response-id? rid))
    (begin
      (standard-protocol-record-firewall-reject! gw)
      (list "400 Bad Request"
            (standard-openai-error-hash "invalid_request_error" "invalid_response_id"
                                        "Malformed response identifier.")
            '()))
    (let* ((dom       (standard-alist-ref auth 'tenant-domain 1001))
           (is-admin? (standard-alist-ref auth 'is-admin #f))
           (rec       (standard-responses-store-get gw rid)))
      (if (or (not rec) (not (or is-admin? (= (standard-alist-ref rec 'tenant-domain -1) dom))))
        (list "404 Not Found"
              (standard-openai-error-hash "invalid_request_error" "response_not_found"
                                          "Response not found in tenant scope.")
              '())
        (if (string=? method "GET")
          (list "200 OK" (standard-build-openai-response-hash rec) `(("X-Request-ID" . ,rid)))
          (begin
            (standard-responses-store-delete! gw rid)
            (let ((gm (.@ gw gpu-mutex)))
              (with-completion-fifo-gate gm
                (with-exception-catcher %standard-serving-routes-record-fault-false!
                  (lambda ()
                    (cloud-daemon-retract-lazy!
                      gw
                      (standard-alist-ref rec 'session-id "")
                      (standard-alist-ref rec 'tenant-domain 1001))))))
            (list "200 OK"
                  (list->hash-table
                    `(("id"      . ,rid)
                      ("object"  . "response.deleted")
                      ("deleted" . #t)))
                  `(("X-Request-ID" . ,rid)))))))))

(def (%handle-admin-tenants gw auth)
  (or (%require-admin-or-403 gw auth)
      (let ((snap (standard-protocol-tenant-snapshot gw)))
        (list "200 OK"
              (list->hash-table
                `(("ok"                    . #t)
                  ("cache_engine"          . "emmu-cache")
                  ("policy_active"         . ,(= (standard-alist-ref snap 'policy-active 0) 1))
                  ("policy_version"        . ,(standard-alist-ref snap 'policy-ver 0))
                  ("concurrency_503_total" . ,(standard-alist-ref snap 'c503 0))
                  ("tenant_count"          . ,(length (standard-alist-ref snap 'tenants '())))
                  ("tenants"               . ,(standard-alist-ref snap 'tenants '()))))
              '()))))

(def (standard-protocol-try-http-route! gw rl body auth run-inference-fn telemetry-thunk
                                        conn: (conn #f))
  (let* ((path  (standard-extract-req-path rl))
         (post? (string-prefix? "POST " rl))
         (get?  (string-prefix? "GET " rl))
         (del?  (string-prefix? "DELETE " rl)))
    (or (distributed-try-http-route! gw rl path body auth)
        (cond
         ((and post? (string=? path "/v1/responses"))
          (%handle-responses-create! gw conn rl body auth run-inference-fn telemetry-thunk))
         ((and (or get? del?) (fx> (string-length path) 14)
               (string-prefix? "/v1/responses/" path))
          (%handle-responses-item! gw (if get? "GET" "DELETE")
                                   (substring path 14 (string-length path)) auth))
         ((and get? (string=? path "/get_model_info"))
          (let* ((t      (telemetry-thunk))
                 (models (standard-alist-ref t 'configured-models '()))
                 (gb     (standard-alist-ref t 'co-resident-gb 0.0))
                 (mpath  (string-append "co-resident-"
                                        (number->string (length models))
                                        "-models-"
                                        (number->string gb)
                                        "gb")))
            (list "200 OK"
                  (list->hash-table
                    `(("model_path"              . ,mpath)
                      ("models"                  . ,models)
                      ("co_resident_models"      . ,(length models))
                      ("co_resident_gb"          . ,gb)
                      ("is_generation"           . #t)
                      ("has_image_understanding" . #f)
                      ("cache_engine"            . "emmu-cache")))
                  '())))
         ((and get? (string=? path "/get_server_info"))
          (let* ((t      (telemetry-thunk))
                 (models (standard-alist-ref t 'configured-models '()))
                 (gb     (standard-alist-ref t 'co-resident-gb 0.0))
                 (slp    (standard-sleep-state-snapshot gw))
                 (ec     (.@ gw emmu-cache))
                 (ps     (if ec ((.@ (.@ IdwrMeshGatewayFeatures. mesh-emmu-cache) pack-stats-alist) ec) '()))
                 (reg    (gateway-protocol-registry gw))
                 (hits   (standard-alist-ref t 'responses-cache-hits 0))
                 (misses (standard-alist-ref t 'responses-cache-misses 0))
                 (tot    (+ hits misses))
                 (hrate  (if (> tot 0) (/ (exact->inexact hits) (exact->inexact tot)) 0.0))
                 (sleeping? (standard-alist-ref slp 'sleeping #f)))
            (list "200 OK"
                  (list->hash-table
                    `(("status"                    . ,(if sleeping? "sleeping" "ok"))
                      ("node_id"                   . ,(gateway-node-id gw))
                      ("is_sleeping"               . ,sleeping?)
                      ("sleep_level"               . ,(standard-alist-ref slp 'level 0))
                      ("sleep_epoch"               . ,(standard-alist-ref slp 'epoch 0))
                      ("cache_engine"              . "emmu-cache")
                      ("protocol_registry_version" . ,((.@ (.@ IdwrMeshGatewayFeatures. protocol-registry) protocol-registry-version) reg))
                      ("protocol_standards"        . ,((.@ (.@ IdwrMeshGatewayFeatures. protocol-registry) protocol-registry-ids) reg))
                      ("models"                    . ,models)
                      ("co_resident_models"        . ,(length models))
                      ("co_resident_gb"            . ,gb)
                      ("requests_running"          . ,(standard-alist-ref t 'inflight-requests 0))
                      ("responses_stored"          . ,(standard-alist-ref t 'responses-stored 0))
                      ("cache_hit_rate"            . ,hrate)
                      ("cross_model_transfers"     . ,(standard-alist-ref t 'responses-cross-model 0))
                      ("policy_version"            . ,(standard-alist-ref t 'auth-policy-version 0))
                      ("packstore"
                       . ,(list->hash-table
                            `(("generation"        . ,(standard-alist-ref ps 'generation 0))
                              ("live_entries"      . ,(standard-alist-ref ps 'live-entries 0))
                              ("retracted_entries" . ,(standard-alist-ref ps 'retracted-entries 0))
                              ("restore_syscalls"  . ,(standard-alist-ref t 'pack-restore-syscalls 0)))))
                      ("memory"
                       . ,(list->hash-table
                            `(("peak_phys_mb"       . ,(standard-alist-ref t 'peak-phys-mb 0))
                              ("last_resident_mb"   . ,(standard-alist-ref t 'last-resident-mb 0))
                              ("peak_mtl_mb"        . ,(standard-alist-ref t 'peak-mtl-mb 0))
                              ("darwin_headroom_mb" . ,(standard-alist-ref t 'darwin-headroom-mb 0)))))))
                  '())))
         ((and get? (string=? path "/is_sleeping"))
          (let ((slp (standard-sleep-state-snapshot gw)))
            (list "200 OK"
                  (list->hash-table
                    `(("is_sleeping" . ,(standard-alist-ref slp 'sleeping #f))
                      ("level"       . ,(standard-alist-ref slp 'level 0))
                      ("sleep_epoch" . ,(standard-alist-ref slp 'epoch 0))))
                  '())))
         ((and post? (string=? path "/sleep"))
          (or (%require-admin-or-403 gw auth)
              (let* ((obj (http-json-parse body))
                     (lvl (standard-parse-sleep-level rl obj)))
                (let-values (((ck word ep)
                              (standard-sleep-enter!
                                gw lvl
                                (lambda () (packstore-checkpoint-paged-bank! gw)))))
                  (audit-trail-record-event! gw "vllm_sleep" 200 rl "admin-http" 0
                                             (string-append "level=" (number->string word)))
                  (list "200 OK"
                        (list->hash-table
                          `(("ok"                    . #t)
                            ("is_sleeping"           . #t)
                            ("level"                 . ,word)
                            ("sleep_epoch"           . ,ep)
                            ("cache_engine"          . "emmu-cache")
                            ("checkpoint_generation" . ,(standard-alist-ref ck 'pack-generation 0))))
                        '())))))
         ((and post? (string=? path "/wake_up"))
          (or (%require-admin-or-403 gw auth)
              (let-values (((rh ep)
                            (standard-sleep-wake!
                              gw
                              (lambda () (packstore-rehydrate-paged-bank! gw)))))
                (audit-trail-record-event! gw "vllm_wake_up" 200 rl "admin-http" 0 "resumed")
                (list "200 OK"
                      (list->hash-table
                        `(("ok"                  . #t)
                          ("is_sleeping"         . #f)
                          ("sleep_epoch"         . ,ep)
                          ("cache_engine"        . "emmu-cache")
                          ("rehydrated_sessions" . ,(standard-alist-ref rh 'rehydrated-sessions 0))))
                      '()))))
         ((and post? (or (string=? path "/reset_prefix_cache")
                         (string=? path "/flush_cache")))
          (or (%require-admin-or-403 gw auth)
              (let* ((gm (.@ gw gpu-mutex))
                     (cr (with-completion-fifo-gate gm
                           (cloud-daemon-maybe-auto-compact! gw 1))))
                (audit-trail-record-event! gw "cache_flush" 200 rl "admin-http" 0 path)
                (list "200 OK"
                      (list->hash-table
                        `(("ok"                . ,(standard-alist-ref cr 'ok #t))
                          ("cache_engine"      . "emmu-cache")
                          ("compacted"         . ,(standard-alist-ref cr 'compacted #f))
                          ("generation"        . ,(standard-alist-ref cr 'generation 0))
                          ("live_entries"      . ,(standard-alist-ref cr 'live-entries 0))
                          ("retracted_entries" . ,(standard-alist-ref cr 'retracted-after 0))))
                      '()))))
         ((and get? (string=? path "/admin/tenants"))
          (%handle-admin-tenants gw auth))
         (else #f)))))
