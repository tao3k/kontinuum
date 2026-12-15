;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO Prototype Method Inheritance Base for Distributed Control-Plane
;;; Protocols (`server/idwr-mesh/controlplane-protocol-base.ss`, Pure
;;; `:clan/poo/object` without `:clan/poo/mop` CLOS overhead).
;;;
;;; Every control-plane protocol inherits directly via:
;;;   `(.def (MyProtocol. self [ControlPlaneProtocolBase.]) ...)`
;;; inheriting `base-proto`, `default-proto`, `load-file`, `load-datum`,
;;; `->json`, `decode-req`, `with-lock`, `status-line`, `json-resp`,
;;; `reload!`, `handle-reload-http!`, and `format-metrics` with zero boilerplate.

(export ControlPlaneProtocolBase.)

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@ .ref .+ .call)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor)

(.def (ControlPlaneProtocolBase. self)
  cache-engine: 'emmu-cache
  role:         'cluster-control-plane-protocol
  id-key:       "protocol_id"
  proto-key:    "protocol"
  reload-error: "invalid_protocol"

  ;; Override in child prototypes only when extra cross-field bounds are needed.
  validate!: (lambda (p) p)

  ;; Derived directly from `contract`'s `default:` annotations (true incremental inheritance).
  base-proto: (record-defaults (.@ self contract))

  ;; Composes embedded compile-time JSON layer onto `base-proto` + validates.
  default-proto: (lambda ()
                   ((.@ self validate!)
                    (proto-compose (.@ self default-layer) (.@ self base-proto))))

  ;; Unified 3-in-1 runtime loaders: file path, hash-table datum, or JSON text.
  load-file: (lambda (path (base #f))
               ((.@ self validate!)
                (json-proto-decode (.@ self contract) path
                                   base: (or base (.call self default-proto))
                                   file?: #t)))

  load-datum: (lambda (datum (base #f) (src "inline"))
                ((.@ self validate!)
                 (json-proto-decode (.@ self contract) datum
                                    base: (or base (.call self default-proto))
                                    source: src)))

  ;; Strong-typed serializer via `proto->json-hash` (zero manual hash-table copy-paste!).
  ->json: (lambda (p)
            (proto->json-hash (.@ self contract) p))

  ;; Strong-typed HTTP request body decoder with automatic `record-defaults` hydration.
  decode-req: (lambda (req-contract body (src "http-request"))
                (json-proto-decode req-contract body source: src))

  ;; Router owned-mutex guard shared by all control-plane modules.
  with-lock: (lambda (r thunk)
               (mesh-with-owned-lock (.@ r mtx) thunk))

  ;; Standard HTTP status-line helper.
  status-line: (lambda (code)
                 (cond
                  ((= code 200) "200 OK")
                  ((= code 400) "400 Bad Request")
                  ((= code 403) "403 Forbidden")
                  ((= code 404) "404 Not Found")
                  ((= code 409) "409 Conflict")
                  ((= code 429) "429 Too Many Requests")
                  ((= code 503) "503 Service Unavailable")
                  (else "500 Internal Server Error")))

  ;; Concise JSON HTTP responder.
  json-resp: (lambda (conn code pairs)
               (http-write-json-response conn (.call self status-line code) (list->hash-table pairs)))

  ;; Inherited admin-guarded hot-reload mutation on `(.ref r state-slot)`'s `proto-box`.
  reload!: (lambda (r path datum)
             (.call self with-lock r
               (lambda ()
                 (with-exception-catcher
                   (lambda (e)
                     `((ok . #f) (status . 400)
                       (error . ,(with-output-to-string (lambda () (display e))))))
                   (lambda ()
                     (let* ((st  (.ref r (.@ self state-slot)))
                            (nxt (atomic-box-update! (.@ st proto-box)
                                   (lambda (base)
                                     (cond
                                      ((and (string? path) (> (string-length path) 0))
                                       (.call self load-file path base))
                                      ((hash-table? datum)
                                       (.call self load-datum datum base "admin-http"))
                                      (else (error "missing_path_or_spec")))))))
                       `((ok . #t) (status . 200)
                         (proto-id . ,(.ref nxt (.@ self id-slot)))
                         (proto-json . ,(.call self ->json nxt)))))))))

  ;; Inherited HTTP handler for `POST /admin/cluster/.../load`.
  handle-reload-http!: (lambda (r conn body admin-ok?)
                         (if (not admin-ok?)
                           (.call self json-resp conn 403 '(("ok" . #f) ("error" . "admin_required")))
                           (let* ((obj  (http-json-parse body))
                                  (p    (http-json-extract-str obj "path" ""))
                                  (spec (hash-get obj "spec"))
                                  (res  (cond
                                         ((> (string-length p) 0) (.call self reload! r p #f))
                                         ((hash-table? spec)      (.call self reload! r #f spec))
                                         (else '((ok . #f) (status . 400) (error . "missing_path_or_spec"))))))
                             (if (let ((a (assoc 'ok res))) (and a (cdr a)))
                               (.call self json-resp conn 200
                                 `(("ok"              . #t)
                                   ("cache_engine"    . "emmu-cache")
                                   (,(.@ self id-key) . ,(cdr (assoc 'proto-id res)))
                                   (,(.@ self proto-key) . ,(cdr (assoc 'proto-json res)))))
                               (.call self json-resp conn 400
                                 `(("ok"    . #f)
                                   ("error" . ,(let ((a (assoc 'error res)))
                                                 (if a (cdr a) (.@ self reload-error))))))))))

  ;; Declarative Prometheus text-format emitter: `specs` is `((name type val) ...)`.
  format-metrics: (lambda (specs)
                    (apply string-append
                      (map (lambda (sp)
                             (let ((name (car sp)) (typ (cadr sp)) (val (caddr sp)))
                               (string-append "# TYPE " name " " typ "\n"
                                              name " " (number->string val) "\n")))
                           specs))))
