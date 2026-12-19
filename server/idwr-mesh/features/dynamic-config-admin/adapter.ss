;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature Adapter: DynamicConfigAdmin
;;; (`server/idwr-mesh/features/dynamic-config-admin/adapter.ss`).
;;;
;;; Owns the admin-gated `/v1/admin/config/*` HTTP adapter bridging:
;;;   1. `RuntimeGraphAdmin` (`/v1/admin/config/runtime-graph/{status,plan,hot-reload-check}`)
;;;   2. `Runtime.Config` (`make-dynamic-config-http-dispatch`) + post-200 gateway catalog sync
;;;
;;; Keeps `server/idwr-mesh/mesh-gateway-routes.ss` pure HTTP server transport/dispatch.

(export dynamic-config-admin-handle-route!)

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/runtime/config/dynamic-config
                 dynamic-config-runtime?
                 make-dynamic-config-http-dispatch)
        (only-in :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
                 http-json-parse)
        (only-in :tao3k/kontinuum/server/idwr-mesh/mesh-gateway-state
                 mesh-gateway-dynamic-config
                 mesh-gateway-sync-dynamic-config!)
        (only-in :tao3k/kontinuum/server/idwr-mesh/features/runtime-graph-admin/adapter
                 runtime-graph-admin-try-http-route!))

(declare (block) (standard-bindings) (extended-bindings))

(def (%admin-status-line-for-code code)
  (case code
    ((200) "200 OK")
    ((403) "403 Forbidden")
    ((404) "404 Not Found")
    ((409) "409 Conflict")
    ((422) "422 Unprocessable Entity")
    (else  "400 Bad Request")))

;; Admin-gated `/v1/admin/config/*` adapter: returns `(status-line . json-hash)` or `#f`.
(def (dynamic-config-admin-handle-route! gw rl body auth)
  (let* ((parts  (string-split rl #\space))
         (method (if (pair? parts) (car parts) ""))
         (path   (if (and (pair? parts) (pair? (cdr parts))) (cadr parts) "")))
    (if (not (or (and (fx>= (string-length path) 16)
                      (string=? (substring path 0 16) "/v1/admin/config"))
                 (and (fx>= (string-length path) 21)
                      (string=? (substring path 0 21) "/v1/idwr/module-graph"))))
      #f
      (let ((is-admin? (and (list? auth)
                            (let ((p (assoc 'is-admin auth)))
                              (and p (cdr p) #t)))))
        (if (not is-admin?)
          (cons "403 Forbidden"
                (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
          (or (runtime-graph-admin-try-http-route! gw method path body)
              (let* ((ctrl (and gw (.@ gw ctrl)))
                     (rt   (and ctrl (mesh-gateway-dynamic-config ctrl))))
                (if (not (dynamic-config-runtime? rt))
                  (cons "503 Service Unavailable"
                        (list->hash-table '(("ok" . #f) ("error" . "dynamic_config_not_attached"))))
                  (let ((dispatch (make-dynamic-config-http-dispatch rt)))
                    (call-with-values
                      (lambda () (dispatch method path body))
                      (lambda res
                        (if (or (null? res) (not (car res)))
                          #f
                          (let ((code      (car res))
                                (resp-json (caddr res)))
                            (when (and (fixnum? code) (fx= code 200))
                              (mesh-gateway-sync-dynamic-config! ctrl))
                            (cons (%admin-status-line-for-code code)
                                  (http-json-parse resp-json)))))))))))))))
