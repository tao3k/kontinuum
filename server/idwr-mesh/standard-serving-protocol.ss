;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Standard Serving Protocol Convergence — OpenAI Responses
;;; API (`POST /v1/responses`, `GET /v1/responses/{id}`, `DELETE /v1/responses/{id}`
;;; with same-model stateful recall, cross-model Universal Spectral Basis EMMU
;;; continuation, branching/forking & cross-tenant 404 isolation), vLLM/SGLang
;;; Control Plane (`POST /sleep`, `POST /wake_up`, `GET /is_sleeping`,
;;; `POST /reset_prefix_cache`, `POST /flush_cache`, `GET /get_model_info`,
;;; `GET /get_server_info`), Per-Tenant In-Flight Concurrency Backpressure
;;; (`max_inflight` -> HTTP 503 + `Retry-After`), Zero-8D Admin View
;;; (`GET /admin/tenants`) & RFC 8594 Deprecation Headers (`Deprecation: true`,
;;; `Link: <successor>; rel="successor-version"`) for Deprecated `/v1/8d/*`
;;; Routes (`server/idwr-mesh/standard-serving-protocol.ss`, `REQ-IDWR-93`,
;;; 266-Mutant / 40th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

(export MeshStandardServingProtocol.
        standard-deprecation-headers
        standard-concurrency-try-enter!
        standard-concurrency-leave!
        standard-sleep-check-503!
        standard-protocol-try-http-route!
        standard-serving-protocol-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-cache
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/universal-spectral-basis
        :tao3k/kontinuum/server/idwr-mesh/paged-multiturn-bank
        :tao3k/kontinuum/server/idwr-mesh/packstore-restart-recovery
        :tao3k/kontinuum/server/idwr-mesh/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/idwr-mesh/packstore-cloud-daemon
        :tao3k/kontinuum/server/idwr-mesh/packstore-ratelimit-audit
        :tao3k/kontinuum/server/idwr-mesh/protocol-registry
        :tao3k/kontinuum/server/idwr-mesh/distributed-cache-affinity)

(.def (MeshStandardServingProtocol. self)
  cache-engine: 'emmu-cache
  role:         'standard-serving-protocol-convergence)

(def (%aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def (%extract-req-path rl)
  (let* ((s1 (http-str-find-sub rl " " 0))
         (p0 (if s1 (+ s1 1) 0))
         (s2 (or (http-str-find-sub rl " " p0) (string-length rl)))
         (q  (http-str-find-sub rl "?" p0))
         (en (if (and q (< q s2)) q s2)))
    (substring rl p0 en)))

(def (%model-family s)
  (if (http-str-find-sub (string-downcase s) "gemma" 0) "gemma" "qwen"))

(def (%canonical-model s)
  (if (string=? (%model-family s) "gemma") "gemma-4-26b-a4b" "qwen4-35b-a3b"))

(def (%extract-response-input obj)
  (let ((inp (hash-get obj "input")))
    (cond
     ((and (string? inp) (> (string-length inp) 0)) inp)
     ((pair? inp)
      (let lp ((xs inp) (last-s #f))
        (if (null? xs)
          (or last-s (http-json-extract-last-content obj "Kontinuum standard serving."))
          (let* ((it (car xs))
                 (c  (cond
                      ((string? it) it)
                      ((hash-table? it)
                       (let ((cv (hash-get it "content")))
                         (cond
                          ((string? cv) cv)
                          ((pair? cv)
                           (let ((first-c (car cv)))
                             (and (hash-table? first-c) (hash-get first-c "text"))))
                          (else (hash-get it "text")))))
                      (else #f))))
            (lp (cdr xs) (if (and (string? c) (> (string-length c) 0)) c last-s))))))
     (else (http-json-extract-last-content obj "Kontinuum standard serving.")))))

(def (%openai-error-hash typ code msg)
  (list->hash-table
    `(("error" . ,(list->hash-table
                    `(("type"    . ,typ)
                      ("code"    . ,code)
                      ("message" . ,msg)))))))

(def (%parse-sleep-level rl obj)
  (let ((bl (hash-get obj "level")))
    (if (and (integer? bl) (>= bl 1) (<= bl 2))
      (inexact->exact bl)
      (let ((p (http-str-find-sub rl "level=" 0)))
        (if (and p (< (+ p 6) (string-length rl))
                 (char=? (string-ref rl (+ p 6)) #\2))
          2 1)))))

;; RFC 8594 deprecation headers attached automatically to deprecated `/v1/8d/*` routes.
(def (standard-deprecation-headers rl)
  (if (not (http-str-find-sub rl "/v1/8d/" 0))
    '()
    (let ((succ
           (cond
            ((or (http-str-find-sub rl "/v1/8d/telemetry" 0)
                 (http-str-find-sub rl "/v1/8d/diagnostics" 0))
             "/get_server_info")
            ((or (http-str-find-sub rl "/v1/8d/emmu/compact" 0)
                 (http-str-find-sub rl "/v1/8d/packstore/auto-compact" 0))
             "/flush_cache")
            ((http-str-find-sub rl "/v1/8d/admin/reload-policy" 0)
             "/admin/reload-policy")
            ((http-str-find-sub rl "/v1/8d/admin/audit-tail" 0)
             "/admin/audit/tail")
            ((http-str-find-sub rl "/v1/8d/admin/audit-verify" 0)
             "/admin/audit/verify")
            (else "/v1/responses"))))
      `(("Deprecation" . "true")
        ("Sunset"      . "Wed, 31 Dec 2026 23:59:59 GMT")
        ("Link"        . ,(string-append "<" succ ">; rel=\"successor-version\""))))))

;; Per-tenant in-flight concurrency gate (`max_inflight` -> HTTP 503 + Retry-After: 1).
(def (standard-concurrency-try-enter! gw rl auth)
  (let* ((tok (let ((p (assoc 'bearer-token auth))) (and p (cdr p))))
         (cap (let ((p (assoc 'max-inflight auth))) (if p (cdr p) 0)))
         (dom (let ((p (assoc 'tenant-domain auth))) (if p (cdr p) 0))))
    (if (or (not (string? tok)) (<= cap 0))
      `((ok . #t) (acquired . #f))
      (let* ((lc  (.@ gw lifecycle))
             (mtx (.@ lc mtx))
             (res (dynamic-wind
                    (lambda () (mutex-lock! mtx))
                    (lambda ()
                      (let* ((tbl (unbox (.@ lc tenant-inflight-box)))
                             (cur (or (hash-get tbl tok) 0)))
                        (if (>= cur cap)
                          (begin
                            (set-box! (.@ lc tenant-inflight-503-box)
                                      (+ (unbox (.@ lc tenant-inflight-503-box)) 1))
                            `((ok . #f) (status . 503) (retry-after . 1)
                              (error . "tenant_concurrency_limit_exceeded")
                              (max-inflight . ,cap) (active-inflight . ,cur)))
                          (begin
                            (hash-put! tbl tok (+ cur 1))
                            `((ok . #t) (acquired . #t) (token . ,tok))))))
                    (lambda () (mutex-unlock! mtx)))))
        (unless (%aref res 'ok #f)
          (audit-trail-record-event! gw "concurrency_503" 503 rl tok dom
                                     "tenant_concurrency_limit_exceeded"))
        res))))

(def (standard-concurrency-leave! gw enter-res)
  (when (%aref enter-res 'acquired #f)
    (let* ((tok (%aref enter-res 'token #f))
           (lc  (.@ gw lifecycle))
           (mtx (.@ lc mtx)))
      (when (string? tok)
        (dynamic-wind
          (lambda () (mutex-lock! mtx))
          (lambda ()
            (let* ((tbl (unbox (.@ lc tenant-inflight-box)))
                   (cur (or (hash-get tbl tok) 0)))
              (if (<= cur 1)
                (hash-remove! tbl tok)
                (hash-put! tbl tok (- cur 1)))))
          (lambda () (mutex-unlock! mtx)))))))

;; vLLM sleep gate: rejects inference with HTTP 503 + Retry-After: 1 while sleeping.
(def (standard-sleep-check-503! gw)
  (let ((lc (.@ gw lifecycle)))
    (if (not (unbox (.@ lc sleeping-box)))
      #f
      (let ((mtx (.@ lc mtx)))
        (dynamic-wind
          (lambda () (mutex-lock! mtx))
          (lambda ()
            (set-box! (.@ lc sleep-503-box) (+ (unbox (.@ lc sleep-503-box)) 1)))
          (lambda () (mutex-unlock! mtx)))
        (list "503 Service Unavailable"
              (%openai-error-hash "server_error" "server_sleeping"
                                  "Server is sleeping; invoke POST /wake_up to resume.")
              '(("Retry-After" . "1")))))))

(def (%build-openai-response-hash rec)
  (let* ((rid     (%aref rec 'id ""))
         (prev-id (%aref rec 'previous-response-id ""))
         (in-tok  (%aref rec 'input-tokens 1))
         (out-tok (%aref rec 'output-tokens 1))
         (c-tok   (%aref rec 'cached-tokens 0))
         (base
           `(("id"         . ,rid)
             ("object"     . "response")
             ("created_at" . ,(%aref rec 'created-at 0))
             ("status"     . "completed")
             ("model"      . ,(%aref rec 'model "qwen4-35b-a3b"))
             ("output"     . ,(list
                                (list->hash-table
                                  `(("id"      . ,(string-append "msg_" rid))
                                    ("type"    . "message")
                                    ("status"  . "completed")
                                    ("role"    . "assistant")
                                    ("content" . ,(list
                                                    (list->hash-table
                                                      `(("type" . "output_text")
                                                        ("text" . ,(%aref rec 'output-text ""))))))))))
             ("usage"      . ,(list->hash-table
                                `(("input_tokens"  . ,in-tok)
                                  ("output_tokens" . ,out-tok)
                                  ("total_tokens"  . ,(+ in-tok out-tok))
                                  ("input_tokens_details"
                                   . ,(list->hash-table
                                        `(("cached_tokens" . ,c-tok))))))))))
    (list->hash-table
      (if (> (string-length prev-id) 0)
        (cons `("previous_response_id" . ,prev-id) base)
        base))))

(def (%handle-responses-create! gw conn rl body auth run-inference-fn)
  (or (standard-sleep-check-503! gw)
      (let* ((lc        (.@ gw lifecycle))
             (mtx       (.@ lc mtx))
             (obj       (http-json-parse body))
             (raw-model (http-json-extract-str obj "model" "qwen4-35b-a3b"))
             (model     (%canonical-model raw-model))
             (prompt    (%extract-response-input obj))
             (prev-id   (http-json-extract-str obj "previous_response_id" ""))
             (cache-key (http-json-extract-str obj "prompt_cache_key" ""))
             (stream?   (if (hash-key? obj "stream") (http-json-extract-bool obj "stream" #f) #f))
             (store?    (if (hash-key? obj "store") (http-json-extract-bool obj "store" #t) #t))
             (max-tok   (http-json-extract-int obj "max_output_tokens"
                          (http-json-extract-int obj "max_tokens" 6)))
             (dom       (if (hash-key? obj "tenant_domain")
                          (http-json-extract-int obj "tenant_domain" 1001)
                          (%aref auth 'tenant-domain 1001)))
             (is-admin? (%aref auth 'is-admin #f))
             (eff-quota (%aref auth 'effective-quota 0))
             (parent    (and (> (string-length prev-id) 0)
                             (dynamic-wind
                               (lambda () (mutex-lock! mtx))
                               (lambda () (hash-get (unbox (.@ lc responses-store-box)) prev-id))
                               (lambda () (mutex-unlock! mtx))))))
        (if (and (> (string-length prev-id) 0)
                 (or (not parent)
                     (not (or is-admin? (= (%aref parent 'tenant-domain -1) dom)))))
          (list "404 Not Found"
                (%openai-error-hash "invalid_request_error" "response_not_found"
                                    "Previous response not found in tenant scope.")
                '())
          (let* ((seq (dynamic-wind
                        (lambda () (mutex-lock! mtx))
                        (lambda ()
                          (let ((s (+ (unbox (.@ lc responses-seq-box)) 1)))
                            (set-box! (.@ lc responses-seq-box) s) s))
                        (lambda () (mutex-unlock! mtx))))
                 (rid (string-append "resp_" (gateway-node-id gw) "_" (number->string seq)))
                 (created-at (inexact->exact (floor (time->seconds (current-time)))))
                 (cross-model? (and parent
                                    (not (string=? (%model-family (%aref parent 'model ""))
                                                   (%model-family model)))))
                 (branch-idx
                   (if (and parent (not cross-model?))
                     (dynamic-wind
                       (lambda () (mutex-lock! mtx))
                       (lambda ()
                         (let* ((cb (%aref parent 'children-box #f))
                                (n  (if cb (unbox cb) 0)))
                           (when cb (set-box! cb (+ n 1)))
                           n))
                       (lambda () (mutex-unlock! mtx)))
                     0))
                 (sid
                   (cond
                    (cross-model? (string-append "resp-xm-" rid))
                    ((and parent (= branch-idx 0)) (%aref parent 'session-id rid))
                    (parent (string-append (%aref parent 'session-id rid) "-b" (number->string (+ branch-idx 1))))
                    ((> (string-length cache-key) 0) cache-key)
                    (else (string-append "resp-s-" rid))))
                 (_xm (when cross-model?
                        (let ((pp (%aref parent 'prompt-text prompt)))
                          (if (string=? (%model-family (%aref parent 'model "")) "qwen")
                            (universal-basis-transfer! gw pp prompt sid dom)
                            (universal-basis-transfer! gw prompt pp sid dom)))))
                 (bridge (and cross-model?
                              (string-append (%aref parent 'model "") "->" model)))
                 (pre-cache-st (cond (cross-model? "CROSS_MODEL_TRANSFER")
                                     (parent "HIT")
                                     (else "MISS")))
                 (aff-hdrs (distributed-affinity-headers gw dom rid sid cache-key))
                 (finalize-rec!
                   (lambda (res)
                     (let* ((out-txt   (%aref res 'text ""))
                            (in-toks   (max 1 (quotient (+ (string-length prompt) 3) 4)))
                            (out-toks  (max 1 (%aref res 'n-tokens 1)))
                            (p-recalled (> (%aref res 'paged-recall 0) 0))
                            (cache-st  (cond (cross-model? "CROSS_MODEL_TRANSFER")
                                             ((or parent p-recalled) "HIT")
                                             (else "MISS")))
                            (c-toks    (cond (cross-model? (max 1 (%aref parent 'input-tokens 4)))
                                             (parent (max 1 (%aref parent 'input-tokens 4)))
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
                                   (children-box         . ,(box 0))))
                            (hdrs (append
                                    `(("X-Request-ID"   . ,rid)
                                      ("X-Cache-Status" . ,cache-st))
                                    (if bridge `(("X-Cache-Model-Bridge" . ,bridge)) '())
                                    (if (and parent (not cross-model?) (> branch-idx 0))
                                      '(("X-Branch-Fork" . "true")) '())
                                    aff-hdrs)))
                       (dynamic-wind
                         (lambda () (mutex-lock! mtx))
                         (lambda ()
                           (when store?
                             (hash-put! (unbox (.@ lc responses-store-box)) rid rec))
                           (if (string=? cache-st "MISS")
                             (set-box! (.@ lc responses-misses-box) (+ (unbox (.@ lc responses-misses-box)) 1))
                             (set-box! (.@ lc responses-hits-box) (+ (unbox (.@ lc responses-hits-box)) 1)))
                           (when cross-model?
                             (set-box! (.@ lc responses-cross-model-box)
                                       (+ (unbox (.@ lc responses-cross-model-box)) 1))))
                         (lambda () (mutex-unlock! mtx)))
                       (cons (%build-openai-response-hash rec) hdrs)))))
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
                  (let ((code (%aref res 'status 500)))
                    (list (cond ((= code 429) "429 Too Many Requests")
                                ((= code 403) "403 Forbidden")
                                (else "400 Bad Request"))
                          (%openai-error-hash "invalid_request_error"
                                              (%aref res 'error "inference_failed")
                                              (%aref res 'error "inference_failed"))
                          '()))
                  (let ((fin (finalize-rec! res)))
                    (list "200 OK" (car fin) (cdr fin)))))))))))

(def (%handle-responses-item! gw method rid auth)
  (let* ((lc        (.@ gw lifecycle))
         (mtx       (.@ lc mtx))
         (dom       (%aref auth 'tenant-domain 1001))
         (is-admin? (%aref auth 'is-admin #f))
         (rec       (dynamic-wind
                      (lambda () (mutex-lock! mtx))
                      (lambda () (hash-get (unbox (.@ lc responses-store-box)) rid))
                      (lambda () (mutex-unlock! mtx)))))
    (if (or (not rec) (not (or is-admin? (= (%aref rec 'tenant-domain -1) dom))))
      (list "404 Not Found"
            (%openai-error-hash "invalid_request_error" "response_not_found"
                                "Response not found in tenant scope.")
            '())
      (if (string=? method "GET")
        (list "200 OK" (%build-openai-response-hash rec) `(("X-Request-ID" . ,rid)))
        (begin
          (dynamic-wind
            (lambda () (mutex-lock! mtx))
            (lambda () (hash-remove! (unbox (.@ lc responses-store-box)) rid))
            (lambda () (mutex-unlock! mtx)))
          (let ((gm (.@ gw gpu-mutex)))
            (dynamic-wind
              (lambda () (mutex-lock! gm))
              (lambda ()
                (with-exception-catcher (lambda (_e) #f)
                  (lambda ()
                    (cloud-daemon-retract-lazy! gw (%aref rec 'session-id "") (%aref rec 'tenant-domain 1001)))))
              (lambda () (mutex-unlock! gm))))
          (list "200 OK"
                (list->hash-table
                  `(("id"      . ,rid)
                    ("object"  . "response.deleted")
                    ("deleted" . #t)))
                `(("X-Request-ID" . ,rid))))))))

(def (%handle-admin-tenants gw)
  (let* ((lc   (.@ gw lifecycle))
         (mtx  (.@ lc mtx))
         (tcs  (paged-multiturn-all-tenant-counts (.@ gw paged-bank)))
         (snap (dynamic-wind
                 (lambda () (mutex-lock! mtx))
                 (lambda ()
                   (let* ((pol  (unbox (.@ lc auth-policy-box)))
                          (itbl (unbox (.@ lc tenant-inflight-box)))
                          (rows '()))
                     (when pol
                       (hash-for-each
                         (lambda (tok entry)
                           (let* ((doms (cdr (assoc 'allowed-domains entry)))
                                  (act-cl (let lp ((ds doms) (acc 0))
                                            (if (null? ds) acc
                                              (let ((p (assoc (car ds) tcs)))
                                                (lp (cdr ds) (+ acc (if p (cdr p) 0))))))))
                             (set! rows
                               (cons
                                 (list->hash-table
                                   `(("token_mask"              . ,(ratelimit-mask-token tok))
                                     ("allowed_domains"         . ,doms)
                                     ("max_clusters_per_tenant" . ,(cdr (assoc 'max-clusters-per-tenant entry)))
                                     ("max_requests_per_min"    . ,(cdr (assoc 'max-requests-per-min entry)))
                                     ("burst"                   . ,(cdr (assoc 'burst entry)))
                                     ("max_inflight"            . ,(let ((p (assoc 'max-inflight entry))) (if p (cdr p) 0)))
                                     ("active_inflight"         . ,(or (hash-get itbl tok) 0))
                                     ("active_clusters"         . ,act-cl)))
                                 rows))))
                         (cdr (assoc 'tokens pol))))
                     `((policy-active . ,(if pol 1 0))
                       (policy-ver    . ,(unbox (.@ lc auth-policy-version-box)))
                       (c503          . ,(unbox (.@ lc tenant-inflight-503-box)))
                       (tenants       . ,rows))))
                 (lambda () (mutex-unlock! mtx)))))
    (list "200 OK"
          (list->hash-table
            `(("ok"                    . #t)
              ("cache_engine"          . "emmu-cache")
              ("policy_active"         . ,(= (%aref snap 'policy-active 0) 1))
              ("policy_version"        . ,(%aref snap 'policy-ver 0))
              ("concurrency_503_total" . ,(%aref snap 'c503 0))
              ("tenant_count"          . ,(length (%aref snap 'tenants '())))
              ("tenants"               . ,(%aref snap 'tenants '()))))
          '())))

(def (standard-protocol-try-http-route! gw rl body auth run-inference-fn telemetry-thunk
                                        conn: (conn #f))
  (let* ((path (%extract-req-path rl))
         (post? (and (>= (string-length rl) 5) (string=? (substring rl 0 5) "POST ")))
         (get?  (and (>= (string-length rl) 4) (string=? (substring rl 0 4) "GET ")))
         (del?  (and (>= (string-length rl) 7) (string=? (substring rl 0 7) "DELETE "))))
    (or (distributed-try-http-route! gw rl path body auth)
        (cond
     ((and post? (string=? path "/v1/responses"))
      (%handle-responses-create! gw conn rl body auth run-inference-fn))
     ((and (or get? del?) (> (string-length path) 14)
           (string=? (substring path 0 14) "/v1/responses/"))
      (%handle-responses-item! gw (if get? "GET" "DELETE")
                               (substring path 14 (string-length path)) auth))
     ((and get? (string=? path "/get_model_info"))
      (list "200 OK"
            (list->hash-table
              `(("model_path"              . "dual-co-resident-42.66gb")
                ("models"                  . ("qwen4-35b-a3b" "gemma-4-26b-a4b"))
                ("is_generation"           . #t)
                ("has_image_understanding" . #f)
                ("cache_engine"            . "emmu-cache")))
            '()))
     ((and get? (string=? path "/get_server_info"))
      (let* ((t      (telemetry-thunk))
             (ec     (.@ gw emmu-cache))
             (ps     (emmu-cache-pack-stats-alist ec))
             (reg    (gateway-protocol-registry gw))
             (hits   (%aref t 'responses-cache-hits 0))
             (misses (%aref t 'responses-cache-misses 0))
             (tot    (+ hits misses))
             (hrate  (if (> tot 0) (/ (exact->inexact hits) (exact->inexact tot)) 0.0)))
        (list "200 OK"
              (list->hash-table
                `(("status"                    . ,(if (= (%aref t 'server-sleeping 0) 1) "sleeping" "ok"))
                  ("node_id"                   . ,(gateway-node-id gw))
                  ("is_sleeping"               . ,(= (%aref t 'server-sleeping 0) 1))
                  ("sleep_level"               . ,(%aref t 'sleep-level 0))
                  ("cache_engine"              . "emmu-cache")
                  ("protocol_registry_version" . ,(protocol-registry-version reg))
                  ("protocol_standards"        . ,(protocol-registry-ids reg))
                  ("models"                . ("qwen4-35b-a3b" "gemma-4-26b-a4b"))
                  ("co_resident_gb"        . 42.66)
                  ("requests_running"      . ,(%aref t 'inflight-requests 0))
                  ("responses_stored"      . ,(%aref t 'responses-stored 0))
                  ("cache_hit_rate"        . ,hrate)
                  ("cross_model_transfers" . ,(%aref t 'responses-cross-model 0))
                  ("policy_version"        . ,(%aref t 'auth-policy-version 0))
                  ("packstore"
                   . ,(list->hash-table
                        `(("generation"        . ,(%aref ps 'generation 0))
                          ("live_entries"      . ,(%aref ps 'live-entries 0))
                          ("retracted_entries" . ,(%aref ps 'retracted-entries 0))
                          ("restore_syscalls"  . ,(%aref t 'pack-restore-syscalls 0)))))
                  ("memory"
                   . ,(list->hash-table
                        `(("peak_phys_mb"       . ,(%aref t 'peak-phys-mb 0))
                          ("last_resident_mb"   . ,(%aref t 'last-resident-mb 0))
                          ("peak_mtl_mb"        . ,(%aref t 'peak-mtl-mb 0))
                          ("darwin_headroom_mb" . ,(%aref t 'darwin-headroom-mb 0)))))))
              '())))
     ((and get? (string=? path "/is_sleeping"))
      (let ((lc (.@ gw lifecycle)))
        (list "200 OK"
              (list->hash-table
                `(("is_sleeping" . ,(unbox (.@ lc sleeping-box)))
                  ("level"       . ,(unbox (.@ lc sleep-level-box)))))
              '())))
     ((and post? (string=? path "/sleep"))
      (let* ((lc  (.@ gw lifecycle))
             (obj (http-json-parse body))
             (lvl (%parse-sleep-level rl obj))
             (gm  (.@ gw gpu-mutex))
             (ck  (dynamic-wind
                    (lambda () (mutex-lock! gm))
                    (lambda () (packstore-checkpoint-paged-bank! gw))
                    (lambda () (mutex-unlock! gm)))))
        (set-box! (.@ lc sleeping-box) #t)
        (set-box! (.@ lc sleep-level-box) lvl)
        (audit-trail-record-event! gw "vllm_sleep" 200 rl "admin-http" 0
                                   (string-append "level=" (number->string lvl)))
        (list "200 OK"
              (list->hash-table
                `(("ok"                    . #t)
                  ("is_sleeping"           . #t)
                  ("level"                 . ,lvl)
                  ("cache_engine"          . "emmu-cache")
                  ("checkpoint_generation" . ,(%aref ck 'pack-generation 0))))
              '())))
     ((and post? (string=? path "/wake_up"))
      (let* ((lc  (.@ gw lifecycle))
             (gm  (.@ gw gpu-mutex))
             (rh  (dynamic-wind
                    (lambda () (mutex-lock! gm))
                    (lambda ()
                      (with-exception-catcher (lambda (_e) '((ok . #t) (rehydrated-sessions . 0)))
                        (lambda () (packstore-rehydrate-paged-bank! gw))))
                    (lambda () (mutex-unlock! gm)))))
        (set-box! (.@ lc sleeping-box) #f)
        (set-box! (.@ lc sleep-level-box) 0)
        (audit-trail-record-event! gw "vllm_wake_up" 200 rl "admin-http" 0 "resumed")
        (list "200 OK"
              (list->hash-table
                `(("ok"                  . #t)
                  ("is_sleeping"         . #f)
                  ("cache_engine"        . "emmu-cache")
                  ("rehydrated_sessions" . ,(%aref rh 'rehydrated-sessions 0))))
              '())))
     ((and post? (or (string=? path "/reset_prefix_cache")
                     (string=? path "/flush_cache")))
      (let* ((gm (.@ gw gpu-mutex))
             (cr (dynamic-wind
                   (lambda () (mutex-lock! gm))
                   (lambda () (cloud-daemon-maybe-auto-compact! gw 1))
                   (lambda () (mutex-unlock! gm)))))
        (audit-trail-record-event! gw "cache_flush" 200 rl "admin-http" 0 path)
        (list "200 OK"
              (list->hash-table
                `(("ok"                . ,(%aref cr 'ok #t))
                  ("cache_engine"      . "emmu-cache")
                  ("compacted"         . ,(%aref cr 'compacted #f))
                  ("generation"        . ,(%aref cr 'generation 0))
                  ("live_entries"      . ,(%aref cr 'live-entries 0))
                  ("retracted_entries" . ,(%aref cr 'retracted-after 0))))
              '())))
     ((and get? (string=? path "/admin/tenants"))
      (%handle-admin-tenants gw))
     (else #f)))))

(def (standard-serving-protocol-contract-admitted?
      native-only planes-disjoint resp-crud-ok same-hit xm-transfer fork-cnt xtenant-404
      crashes deadlocks sleep-wake-200 sleep-503 sglang-ctrl-200 ctrl-nonadm-403
      gie-metrics conc-503 admin-ten-200 rfc8594-hdr rec-sys disk-gguf
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint resp-crud-ok same-hit xm-transfer fork-cnt xtenant-404
                      crashes deadlocks sleep-wake-200 sleep-503 sglang-ctrl-200 ctrl-nonadm-403
                      gie-metrics conc-503 admin-ten-200 rfc8594-hdr rec-sys disk-gguf
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-standard-serving-protocol-admitted v) 1)))
