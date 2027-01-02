;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature: DynamicConfigAdmin
;;; (`server/http-plane/features/cluster-gateway/features/dynamic-config-admin/objects.ss`).
;;;
;;; Canonical Yuanxu Feature owning admin-gated `/v1/admin/config/*` and
;;; `/v1/idwr/module-graph/*` HTTP dispatch directly inside the Feature triad
;;; (ZERO redundant `adapter.ss` stacking, consuming `IdwrMeshGatewayFeatures.`).

(export dynamic-config-admin-handle-route!
        FeatureExports
        EnableFeature)

(import (only-in :clan/poo/object .def .o .@ object?)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
                 http-json-parse)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
                 mesh-gateway-dynamic-config
                 mesh-gateway-sync-dynamic-config!)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/features/runtime-graph-admin/objects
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

(def (dynamic-config-admin-handle-route! gw rl body auth)
  (let* ((parts  (string-split rl #\space))
         (method (if (pair? parts) (car parts) ""))
         (path   (if (and (pair? parts) (pair? (cdr parts))) (cadr parts) "")))
    (if (not (or (and (fx>= (string-length path) 16)
                      (string=? (substring path 0 16) "/v1/admin/config"))
                 (and (fx>= (string-length path) 26)
                      (string=? (substring path 0 26) "/v1/admin/policy-envelope/"))
                 (and (fx>= (string-length path) 21)
                      (string=? (substring path 0 21) "/v1/idwr/module-graph"))))
      #f
      (let ((is-admin? (and (list? auth)
                            (let ((p (assoc 'is-admin auth)))
                              (and p (cdr p) #t)))))
        (if (not is-admin?)
          (cons "403 Forbidden"
                (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
          (or (let ((pe (.@ IdwrMeshGatewayFeatures. policy-envelope)))
                ((.@ pe try-http-route!) method path (if (string? body) body "")))
              (runtime-graph-admin-try-http-route! gw method path body)
              (let* ((ctrl (and gw (.@ gw ctrl)))
                     (rt   (and ctrl (mesh-gateway-dynamic-config ctrl)))
                     (cfg  (.@ IdwrMeshGatewayFeatures. governed-reload)))
                (if (not ((.@ cfg dynamic-config-runtime?) rt))
                  (cons "503 Service Unavailable"
                        (list->hash-table '(("ok" . #f) ("error" . "dynamic_config_not_attached"))))
                  (let ((dispatch ((.@ cfg make-http-dispatch) rt)))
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

(def FeatureExports
  (.o (feature := 'dynamic-config-admin)
      (owner-module := 'idwr-mesh)
      (summary := "Admin-gated /v1/admin/config/* HTTP feature composing RuntimeGraphAdmin and IdwrMeshGatewayFeatures")
      (handle-route! := dynamic-config-admin-handle-route!)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (dynamic-config-admin := FeatureExports)))
