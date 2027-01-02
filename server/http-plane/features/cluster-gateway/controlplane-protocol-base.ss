;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO Prototype Method Inheritance Base for Distributed Control-Plane
;;; Protocols (`server/http-plane/features/cluster-gateway/controlplane-protocol-base.ss`, Pure
;;; `:clan/poo/object` without `:clan/poo/mop` CLOS overhead).
;;;
;;; Every control-plane protocol inherits directly via:
;;;   `(.def (MyProtocol. self [ControlPlaneProtocolBase.]) ...)`
;;; inheriting `base-proto`, `default-proto`, `load-file`, `load-datum`,
;;; `->json`, `decode-req`, `with-lock`, `status-line`, `json-resp`,
;;; `reload!`, `handle-reload-http!`, and `format-metrics` with zero boilerplate.

(export ControlPlaneProtocolBase.
        controlplane-status-line
        controlplane-status-code-known?
        controlplane-reload-path-safe?
        controlplane-metric-name-valid?
        controlplane-metric-type-valid?
        controlplane-metric-spec-valid?)

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@ .ref .+ .call)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.))

(declare (block) (standard-bindings) (extended-bindings))

;; Load-time immutable O(1) HTTP status-line LUT (read-only after init).
(def +controlplane-default-status-line+ "500 Internal Server Error")

(def +controlplane-http-status-table+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 200 "200 OK")
    (hash-put! ht 400 "400 Bad Request")
    (hash-put! ht 403 "403 Forbidden")
    (hash-put! ht 404 "404 Not Found")
    (hash-put! ht 409 "409 Conflict")
    (hash-put! ht 429 "429 Too Many Requests")
    (hash-put! ht 503 "503 Service Unavailable")
    ht))

;; Load-time immutable O(1) Prometheus metric TYPE whitelist (read-only after init).
(def +controlplane-metric-types+
  (let ((ht (make-hash-table)))
    (hash-put! ht "counter"   #t)
    (hash-put! ht "gauge"     #t)
    (hash-put! ht "histogram" #t)
    (hash-put! ht "summary"   #t)
    (hash-put! ht "untyped"   #t)
    ht))

;; Pre-interned constant admin/reload response payloads (zero per-request consing).
(def +controlplane-admin-required-resp+
  '(("ok" . #f) ("error" . "admin_required")))

(def +controlplane-missing-spec-res+
  '((ok . #f) (status . 400) (error . "missing_path_or_spec")))

(def (controlplane-status-code-known? code) => :boolean
  (and (fixnum? code)
       (hash-key? +controlplane-http-status-table+ code)))

(def (controlplane-status-line code) => :string
  (:- (if (fixnum? code)
        (or (hash-get +controlplane-http-status-table+ code)
            +controlplane-default-status-line+)
        +controlplane-default-status-line+)
      :string))

;; Zero-alloc single-pass reload-path validator: rejects empty strings, ASCII
;; control characters (including NUL/CR/LF), and `..` directory traversal segments.
(def (controlplane-reload-path-safe? p) => :boolean
  (and (string? p)
       (let ((n (string-length p)))
         (and (fx> n 0)
              (if (let lp ((i 0))
                    (cond
                      ((fx>= i n) #t)
                      ((fx<= (char->integer (string-ref p i)) 31) #f)
                      ((and (char=? (string-ref p i) #\.)
                            (fx< (fx+ i 1) n)
                            (char=? (string-ref p (fx+ i 1)) #\.))
                       #f)
                      (else (lp (fx+ i 1)))))
                #t #f)))))

;; Zero-alloc single-pass Prometheus metric name validator (`[A-Za-z_:][A-Za-z0-9_:]*`).
(def (controlplane-metric-name-valid? s) => :boolean
  (and (string? s)
       (let ((n (string-length s)))
         (and (fx> n 0)
              (let ((c0 (char->integer (string-ref s 0))))
                (and (or (and (fx>= c0 65) (fx<= c0 90))
                         (and (fx>= c0 97) (fx<= c0 122))
                         (fx= c0 95)
                         (fx= c0 58))
                     (if (let lp ((i 1))
                           (if (fx>= i n)
                             #t
                             (let ((c (char->integer (string-ref s i))))
                               (if (or (and (fx>= c 65) (fx<= c 90))
                                       (and (fx>= c 97) (fx<= c 122))
                                       (and (fx>= c 48) (fx<= c 57))
                                       (fx= c 95)
                                       (fx= c 58))
                                 (lp (fx+ i 1))
                                 #f))))
                       #t #f)))))))

(def (controlplane-metric-type-valid? typ) => :boolean
  (and (string? typ)
       (hash-key? +controlplane-metric-types+ typ)))

(def (controlplane-metric-spec-valid? sp) => :boolean
  (and (pair? sp)
       (pair? (cdr sp))
       (pair? (cddr sp))
       (null? (cdddr sp))
       (controlplane-metric-name-valid? (car sp))
       (controlplane-metric-type-valid? (cadr sp))
       (let ((v (caddr sp)))
         (and (real? v) (finite? v)))))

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
               ((.@ (.@ IdwrMeshGatewayFeatures. mesh-serving-sync-governor) with-owned-lock) (.@ r mtx) thunk))

  ;; Standard HTTP status-line helper (O(1) immutable fixnum LUT).
  status-line: controlplane-status-line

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
                                      ((and (string? path) (fx> (string-length path) 0))
                                       (unless (controlplane-reload-path-safe? path)
                                         (error "unsafe_reload_path" path))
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
                           (.call self json-resp conn 403 +controlplane-admin-required-resp+)
                           (let* ((obj  (http-json-parse body))
                                  (p    (http-json-extract-str obj "path" ""))
                                  (spec (hash-get obj "spec"))
                                  (res  (cond
                                         ((fx> (string-length p) 0)
                                          (if (controlplane-reload-path-safe? p)
                                            (.call self reload! r p #f)
                                            '((ok . #f) (status . 400) (error . "unsafe_reload_path"))))
                                         ((hash-table? spec) (.call self reload! r #f spec))
                                         (else +controlplane-missing-spec-res+))))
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

  ;; Single-pass validated Prometheus text-format emitter (zero intermediate `map`/`string-append`).
  format-metrics: (lambda (specs)
                    (unless (list? specs)
                      (error "format-metrics: expected list of metric specs" specs))
                    (let ((out (open-output-string)))
                      (let lp ((xs specs))
                        (when (pair? xs)
                          (let ((sp (car xs)))
                            (unless (controlplane-metric-spec-valid? sp)
                              (error "format-metrics: invalid metric spec" sp))
                            (let ((name (car sp)) (typ (cadr sp)) (val (caddr sp)))
                              (display "# TYPE " out)
                              (display name out)
                              (display " " out)
                              (display typ out)
                              (display "\n" out)
                              (display name out)
                              (display " " out)
                              (display val out)
                              (display "\n" out)))
                          (lp (cdr xs))))
                      (get-output-string out))))
