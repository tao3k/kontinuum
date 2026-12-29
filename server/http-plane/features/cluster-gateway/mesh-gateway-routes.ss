;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   MeshGatewayRoutes
;;;
;;; Exception-safe EMMU admin routing, fail-closed chat/SSE routing, bounded-admission
;;; HTTP client dispatcher, and four-state CAS TCP server lifecycle (`start-mesh-gateway-http!`,
;;; `stop-mesh-gateway-http!`).
;;; Pure-Scheme, ZERO raw mutex locking, ZERO custom fan-out wrappers, ZERO C/FFI, strictly typed.

(export mesh-gateway-handle-emmu-route!
        mesh-gateway-handle-dynamic-config-route!
        mesh-gateway-handle-chat-route!
        mesh-gateway-handle-client!
        start-mesh-gateway-http!
        stop-mesh-gateway-http!
        mesh-gateway-routes-fault-count reset-mesh-gateway-routes-fault-count!)

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/features/dynamic-config-admin/objects
                 dynamic-config-admin-handle-route!)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/features/emmu-admin/objects
                 emmu-admin-handle-route!)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-emmu-escape
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-wormhole-attractor
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-predictive-stress
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/universal-spectral-basis
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cross-model-emmu-transfer
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/spectral-cluster-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/paged-multiturn-bank
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-restart-recovery
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-cloud-daemon
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-observability-quota
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/plas-serving-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-protocol
        (except-in :tao3k/kontinuum/server/wire/features/route-dispatch/interface Feature)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-exec
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-server-make-dynamic-mux
                 host-http-server-start!
                 host-http-server-stop!
                 host-http-request-method
                 host-http-request-target
                 host-http-request-header
                 host-http-request-read-body-utf8
                 host-transport-localhost4
                 host-transport-inet-address)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close!)
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops)

(def *mesh-gateway-routes-fault-count* (make-atomic-fxbox 0))
(def (mesh-gateway-routes-fault-count) (atomic-fxbox-ref *mesh-gateway-routes-fault-count* (memory-order acquire)))
(def (reset-mesh-gateway-routes-fault-count!) (atomic-fxbox-set! *mesh-gateway-routes-fault-count* 0 (memory-order release)) (void))
(def (%mesh-gateway-routes-record-fault-false! _e) (atomic-fxbox-fetch-add! *mesh-gateway-routes-fault-count* 1 (memory-order relaxed)) #f)

(declare (block) (standard-bindings) (extended-bindings))

(def (%req-key a k)
  (let ((p (assoc k a)))
    (if p (cdr p) (error "mesh-gateway missing key" k))))

(def (%status-line-for-code code)
  (case code
    ((200) "200 OK")
    ((403) "403 Forbidden")
    ((404) "404 Not Found")
    ((409) "409 Conflict")
    ((422) "422 Unprocessable Entity")
    (else  "400 Bad Request")))

;; Pure HTTP server route delegation into `Server.IdwrMesh` feature `dynamic-config-admin`
;; (zero direct runtime/protocol/OS-probe logic inside HTTP server core).
(def (mesh-gateway-handle-dynamic-config-route! gw rl body auth)
  (dynamic-config-admin-handle-route! gw rl body auth))

;; Pure HTTP server route delegation into `Server.IdwrMesh` feature `emmu-admin`
;; (ZERO direct `:tao3k/kontinuum/runtime/` imports inside HTTP server core).
(def (mesh-gateway-handle-emmu-route! gw rl obj req-dom)
  (emmu-admin-handle-route! gw rl obj req-dom))

(def (mesh-gateway-handle-chat-route! gw conn rl obj bearer req-dom eff-quota)
  (let ((slp (standard-sleep-check-503! gw)))
    (if slp
      (http-write-json-response conn (car slp) (cadr slp) extra-headers: (caddr slp))
      (let ((val (mesh-gateway-validate-chat-request
                   obj default-model: (mesh-gateway-default-model-id (.@ gw ctrl)))))
        (if (not (mesh-gateway-alist-ref val 'ok #f))
          (http-write-json-response conn "400 Bad Request" (mesh-gateway-error-hash val))
          (let* ((model   (%req-key val 'model))
                 (prompt  (%req-key val 'prompt))
                 (max-tok (%req-key val 'max-tokens))
                 (stream? (%req-key val 'stream?))
                 (sess    (%req-key val 'session-id))
                 (paged?  (%req-key val 'paged?))
                 (k-cap   (%req-key val 'k-cap)))
            (if stream?
              (let* ((hdr-sent (make-atomic-box #f))
                     (sse-out-box (make-atomic-box #f))
                     (ensure-sse-hdr!
                       (lambda ()
                         (when (atomic-box-try-set-once! hdr-sent #t)
                           (atomic-box-set! sse-out-box (mesh-http-begin-sse! conn "200 OK" '())))))
                     (res (mesh-gateway-execute-inference!
                            gw model prompt max-tok sess req-dom
                            (lambda (piece idx)
                              (ensure-sse-hdr!)
                              (mesh-http-write-sse-line!
                                (atomic-box-ref sse-out-box)
                                (string-append
                                  "data: "
                                  (http-json-encode
                                    (list->hash-table
                                      `(("id"      . ,(string-append "chatcmpl-" (number->string idx)))
                                        ("object"  . "chat.completion.chunk")
                                        ("model"   . ,model)
                                        ("choices" . ,(list (list->hash-table
                                                              `(("index" . 0)
                                                                ("delta" . ,(list->hash-table `(("content" . ,piece)))))))))))
                                  "\n")))
                            paged-bank?: paged? k-max-cap: k-cap
                            max-clusters-per-tenant: eff-quota)))
                (if (let ((okp (assoc 'ok res))) (and okp (not (cdr okp))))
                  (let ((code (%req-key res 'status)))
                    (when (= code 429)
                      (audit-trail-record-event! gw "quota_429" 429 rl bearer req-dom (%req-key res 'error)))
                    (unless (atomic-box-ref hdr-sent)
                      (http-write-json-response conn (observability-status-line code) (observability-error-hash res))))
                  (begin
                    (ensure-sse-hdr!)
                    (mesh-http-write-sse-line!
                      (atomic-box-ref sse-out-box)
                      (string-append
                        "data: "
                        (http-json-encode
                          (list->hash-table
                            `(("id"           . "chatcmpl-meta")
                              ("object"       . "chat.completion.chunk")
                              ("model"        . ,(%req-key res 'model))
                              ("choices"      . ,(list (list->hash-table
                                                         `(("index"         . 0)
                                                           ("delta"         . ,(make-hash-table))
                                                           ("finish_reason" . "stop")))))
                              ("x_idwr_8d_meta" . ,(mesh-gateway-meta-hash res)))))
                        "\n"))
                    (mesh-http-write-sse-line! (atomic-box-ref sse-out-box) "data: [DONE]\n"))))
              (let ((res (mesh-gateway-execute-inference!
                           gw model prompt max-tok sess req-dom #f
                           paged-bank?: paged? k-max-cap: k-cap
                           max-clusters-per-tenant: eff-quota)))
                (if (let ((okp (assoc 'ok res))) (and okp (not (cdr okp))))
                  (let ((code (%req-key res 'status)))
                    (when (= code 429)
                      (audit-trail-record-event! gw "quota_429" 429 rl bearer req-dom (%req-key res 'error)))
                    (http-write-json-response conn (observability-status-line code) (observability-error-hash res)))
                  (http-write-json-response conn "200 OK"
                    (list->hash-table
                      `(("id"           . "chatcmpl-sync")
                        ("object"       . "chat.completion")
                        ("model"        . ,(%req-key res 'model))
                        ("choices"      . ,(list (list->hash-table
                                                   `(("index"         . 0)
                                                     ("message"       . ,(list->hash-table
                                                                           `(("role"    . "assistant")
                                                                             ("content" . ,(%req-key res 'text)))))
                                                     ("finish_reason" . "stop")))))
                        ("x_idwr_8d_meta" . ,(mesh-gateway-meta-hash res))))))))))))))

(def (%mesh-gateway-dispatch-parsed! gw conn req)
  (let ((lc (.@ gw lifecycle)))
    (when req
      (let ((rl0 (car req)))
        (cond
         ((not (http-rl-valid-target? rl0))
          (http-write-json-response conn "400 Bad Request"
            (list->hash-table '(("ok" . #f) ("error" . "invalid_request_target")))))
         ((http-rl-match? rl0 "GET" "/healthz")
          (let ((hz (cloud-daemon-healthz-response gw)))
            (http-write-json-response conn (car hz) (cdr hz))))
         ((http-rl-match? rl0 "GET" "/readyz")
          (mesh-gateway-sync-dynamic-config! (.@ gw ctrl))
          (let ((rz (cloud-daemon-readyz-response gw telemetry: (mesh-gateway-telemetry-alist gw))))
            (http-write-json-response conn (car rz) (cdr rz))))
         ((http-rl-match? rl0 "GET" "/metrics")
          (http-write-text-response conn "200 OK"
            "text/plain; version=0.0.4; charset=utf-8"
            (observability-format-prometheus-metrics gw (mesh-gateway-telemetry-alist gw))))
         ((not (gateway-lifecycle-enter-request! lc))
          (http-write-json-response conn "503 Service Unavailable"
            (list->hash-table
              '(("ok"           . #f)
                ("error"        . "gateway_draining")
                ("cache_engine" . "emmu-cache")))))
         (else
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (let* ((rl     rl0)
                     (body   (cadr req))
                     (obj    (http-json-parse body))
                     (bearer (http-req-bearer-token req))
                     (auth   (tenant-auth-authorize-request! gw rl obj bearer)))
                (if (not (%req-key auth 'ok))
                  (let ((ra (assoc 'retry-after auth)))
                    (http-write-json-response conn
                      (observability-status-line (%req-key auth 'status))
                      (observability-error-hash auth)
                      extra-headers: (if ra (list (cons "Retry-After" (cdr ra))) '())))
                  (let ((conc (standard-concurrency-try-enter! gw rl auth)))
                    (if (not (%req-key conc 'ok))
                      (http-write-json-response conn "503 Service Unavailable" (observability-error-hash conc)
                        extra-headers: '(("Retry-After" . "1")))
                      (dynamic-wind (lambda () #f)
                        (lambda ()
                          (let* ((eff-quota (%req-key auth 'effective-quota))
                                 (req-dom   (http-resolve-tenant-domain obj auth))
                                 (sp (and req-dom
                                          (standard-protocol-try-http-route! gw rl body auth
                                            (lambda (m p mt s d q cb)
                                              (mesh-gateway-execute-inference!
                                                gw m p mt s d cb paged-bank?: #t k-max-cap: 2 max-clusters-per-tenant: q))
                                            (lambda ()
                                              (mesh-gateway-sync-dynamic-config! (.@ gw ctrl))
                                              (mesh-gateway-telemetry-alist gw)) conn: conn))))
                            (cond
                             ((not req-dom)
                              (http-write-json-response conn "403 Forbidden"
                                (list->hash-table '(("ok" . #f) ("error" . "invalid_tenant_domain")))))
                             ((eq? sp 'streamed) #t)
                             (sp (http-write-json-response conn (car sp) (cadr sp) extra-headers: (caddr sp)))
                             ((http-rl-match? rl "GET" "/health")
                              (mesh-gateway-sync-dynamic-config! (.@ gw ctrl))
                              (http-write-json-response conn "200 OK"
                                (mesh-gateway-health-json (mesh-gateway-active-models (.@ gw ctrl)))))
                             ((http-rl-match? rl "GET" "/v1/models")
                              (mesh-gateway-sync-dynamic-config! (.@ gw ctrl))
                              (http-write-json-response conn "200 OK"
                                (mesh-gateway-models-json (mesh-gateway-active-models (.@ gw ctrl)))))
                             ((http-rl-match? rl "GET" "/v1/profiles")
                              (http-write-json-response conn "200 OK"
                                (mesh-gateway-supported-profiles-json)))
                             ((mesh-gateway-handle-dynamic-config-route! gw rl body auth)
                              => (lambda (dcr)
                                   (http-write-json-response conn (car dcr) (cdr dcr))))
                             ((http-rl-match? rl "GET" "/v1/8d/telemetry")
                              (http-write-json-response conn "200 OK"
                                (http-format-mesh-telemetry-json (mesh-gateway-telemetry-alist gw))
                                extra-headers: (standard-deprecation-headers rl)))
                             ((http-rl-match? rl "POST" "/v1/chat/completions")
                              (unified-dispatch-canonical-chat!
                                "POST" "/v1/chat/completions" body obj
                                (lambda (_valid)
                                  (mesh-gateway-handle-chat-route! gw conn rl obj bearer req-dom eff-quota))
                                (lambda (verdict)
                                  (http-write-json-response conn
                                    (%status-line-for-code (route-ingress-verdict-http-status verdict))
                                    (hash ("error" (route-ingress-verdict-error-code verdict))
                                          ("message" (route-ingress-verdict-reason verdict)))))))
                             (else
                              (let ((emmu-r (mesh-gateway-handle-emmu-route! gw rl obj req-dom)))
                                (if emmu-r
                                  (http-write-json-response conn (car emmu-r) (cdr emmu-r))
                                  (let* ((sid (http-json-extract-str obj "session_id" "default-8d-session"))
                                         (dom req-dom)
                                         (mdl (http-json-extract-str obj "model"
                                                (or (mesh-gateway-default-model-id (.@ gw ctrl)) "default-model")))
                                         (prm (http-json-extract-str obj "prompt" "SysML CBMC Z3 formal proof."))
                                         (er  (or (emmu-escape-try-http-route!
                                                    rl sid dom (.@ gw emmu-cache) (.@ gw emmu-feedback)
                                                    (.@ gw emmu-escape) (.@ gw gpu-mutex))
                                                  (wormhole-try-http-route! gw rl mdl prm sid dom)
                                                  (predictive-try-http-route! gw rl mdl prm)
                                                  (universal-basis-try-http-route! gw rl body sid dom)
                                                  (cross-model-transfer-try-http-route! gw rl body sid dom)
                                                  (spectral-cluster-try-http-route! gw rl body sid dom)
                                                  (paged-multiturn-try-http-route! gw rl body auth)
                                                  (packstore-restart-try-http-route! gw rl body)
                                                  (cloud-daemon-try-http-route! gw rl body)
                                                  (observability-try-http-route! gw rl (lambda () (mesh-gateway-telemetry-alist gw)))
                                                  (tenant-auth-try-http-route! gw rl body)
                                                  (plas-try-http-route! gw rl body)
                                                  (ratelimit-audit-try-http-route! gw rl))))
                                    (if er
                                      (http-write-json-response conn (car er) (cdr er)
                                        extra-headers: (standard-deprecation-headers rl))
                                      (http-write-json-response conn "404 Not Found"
                                        (list->hash-table '(("error" . "not_found"))))))))))))
                        (lambda () (standard-concurrency-leave! gw conc))))))))
            (lambda () (gateway-lifecycle-leave-request! lc)))))))))

(def (%mesh-gateway-handle-native-http! gw native-req native-resp)
  (let ((ctrl (.@ gw ctrl))
        (sink (make-mesh-http-response-sink native-resp)))
    (if (not (mesh-gateway-try-enter-conn! ctrl))
      (http-write-json-response sink "503 Service Unavailable"
        (list->hash-table '(("ok" . #f) ("error" . "gateway_overloaded")))
        extra-headers: '(("Retry-After" . "1")))
      (dynamic-wind
        (lambda () #f)
        (lambda ()
          (with-exception-catcher
            (lambda (e)
              (display-exception e (host-console-error-port))
              (%mesh-gateway-routes-record-fault-false! e))
            (lambda ()
              (let* ((method (host-http-request-method native-req))
                     (target (host-http-request-target native-req))
                     (rl     (string-append method " " target " HTTP/1.1"))
                     (auth   (host-http-request-header native-req "Authorization" ""))
                     (bearer (and (fx> (string-length auth) 0) (http-parse-bearer-auth auth)))
                     (body   (if (or (string=? method "GET") (string=? method "HEAD"))
                               ""
                               (host-http-request-read-body-utf8 native-req)))
                     (hfn    (lambda (nm def) (host-http-request-header native-req nm def)))
                     (req    (list rl body bearer hfn)))
                (%mesh-gateway-dispatch-parsed! gw sink req)))))
        (lambda ()
          (mesh-gateway-leave-conn! ctrl))))))

(def (mesh-gateway-handle-client! gw conn)
  (with-exception-catcher
    (lambda (e)
      (display-exception e (host-console-error-port))
      (with-exception-catcher %mesh-gateway-routes-record-fault-false! (lambda () (host-port-close! conn))))
    (lambda ()
      (let ((req (http-read-request conn)))
        (%mesh-gateway-dispatch-parsed! gw conn req))
      (host-port-close! conn))))

;; Native Gerbil `:std/net/http/server` (`HostHttpServerCap.`) gateway start with
;; four-state CAS lifecycle (`DepthGatedFrechetCapQuantumFillAndStdlibMeshGatewayLaw.lean`).
(def (start-mesh-gateway-http! gw)
  (let ((ctrl (.@ gw ctrl)))
    ;; Four-state CAS prevents double-start listener leaks and post-close resurrection.
    (if (not (mesh-gateway-try-begin-start! ctrl))
      gw
      (let ((httpd-box (make-atomic-box #f)))
        (with-exception-catcher
          (lambda (e)
            (let ((httpd (atomic-box-ref httpd-box)))
              (when httpd
                (with-exception-catcher %mesh-gateway-routes-record-fault-false! (lambda () (host-http-server-stop! httpd)))))
            (atomic-box-set! (.@ gw running-box) #f)
            (atomic-box-set! (.@ gw server-box) #f)
            (mesh-gateway-abort-start! ctrl)
            (raise e))
          (lambda ()
            (let* ((port  (.@ gw port))
                   (addr  (host-transport-inet-address host-transport-localhost4 port))
                   (mux   (host-http-server-make-dynamic-mux
                            (lambda (native-req native-resp)
                              (%mesh-gateway-handle-native-http! gw native-req native-resp))))
                   (httpd (host-http-server-start!
                            mux: mux
                            listen: (list addr)
                            max-connections: 512
                            request-timeout-s: 30
                            response-timeout-s: 300)))
              (atomic-box-set! httpd-box httpd)
              (atomic-box-set! (.@ gw server-box) httpd)
              (atomic-box-set! (.@ gw running-box) #t)
              (if (not (mesh-gateway-finish-start! ctrl))
                (begin
                  (atomic-box-set! (.@ gw running-box) #f)
                  (atomic-box-set! (.@ gw server-box) #f)
                  (with-exception-catcher %mesh-gateway-routes-record-fault-false! (lambda () (host-http-server-stop! httpd)))
                  gw)
                (begin
                  (atomic-box-set! (.@ gw thread-box) #f)
                  gw)))))))))

(def (stop-mesh-gateway-http! gw)
  (let ((ctrl (.@ gw ctrl)))
    (when (mesh-gateway-try-begin-stop! ctrl)
      (atomic-box-set! (.@ gw running-box) #f)
      (let ((httpd (atomic-box-take! (.@ gw server-box))))
        (when httpd
          (with-exception-catcher %mesh-gateway-routes-record-fault-false! (lambda () (host-http-server-stop! httpd)))))
      (atomic-box-set! (.@ gw thread-box) #f)
      (mesh-gateway-wait-drain! ctrl 200)
      (mesh-gateway-finish-stop! ctrl))))
