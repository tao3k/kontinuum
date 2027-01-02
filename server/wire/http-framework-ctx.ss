;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.Wire
;;; Feature:   HttpServerFramework (Pure Predicates, Route Specs & `http-ctx`)
;;;
;;; Extracted from `server/wire/http-framework.ss`: Lean-bound route/auth
;;; predicates, declarative `http-route-spec` / `http-module-mount` descriptors,
;;; and the unified Gerbil-stdlib request/response/SSE context (`http-ctx`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw TCP sockets, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/encoding/json
        (only-in :std/string/misc string-trim string-whitespace?)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-get-or-init!)
        (only-in :tao3k/kontinuum/std/ops/clock now-epoch-s)
        (only-in :tao3k/kontinuum/std/codec/objects
                 still-wire-ring-try-borrow-slot! still-wire-ring-release-slot!)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 OK
                 host-http-status-from-code
                 host-http-status-from-string
                 host-http-request-method host-http-request-target
                 host-http-request-path host-http-request-query
                 host-http-request-header host-http-request-read-body-utf8
                 host-http-response-write! host-http-response-begin!
                 host-transport-buffered-writer-write
                 host-transport-buffered-writer-write-string-utf8
                 host-transport-buffered-writer-flush!)
        (only-in "./epistemic-wire-codec.ss"
                 default-sse-wire-ring encode-sse-delta-into!
                 encode-sse-delta-u8 +sse-done-still-u8+))

(export
  ;; Internal fault recorders shared with `http-framework.ss`
  %hfw-record-fault!
  %hfw-record-fault-false!
  http-framework-fault-count
  reset-http-framework-fault-count!
  ;; Pure Lean-bound predicates
  http-framework-path-smuggling?
  http-framework-dispatch-priority
  http-framework-route-conflicts?
  http-framework-route-bundle-admissible?
  http-framework-bearer-authorized?
  ;; Declarative route & POO feature module mount descriptors
  (struct-out http-route-spec)
  make-http-route
  (struct-out http-module-mount)
  make-http-feature-mount
  ;; Unified request/response context backed by Gerbil stdlib
  (struct-out http-ctx)
  open-http-ctx
  make-http-raw-ctx
  http-ctx-header
  http-ctx-body-utf8
  http-ctx-read-json-strict
  http-ctx-sse-started?
  http-ctx-begin-sse!
  http-ctx-send-json!
  http-ctx-send-error!
  http-ctx-send-sse-json!
  http-ctx-send-sse-delta!
  http-ctx-send-sse-reasoning-delta!
  http-ctx-send-sse-done!)

(def *http-framework-faults* (make-atomic-fxbox 0))
(def (http-framework-fault-count) => :fixnum
  (:- (atomic-fxbox-ref *http-framework-faults* (memory-order acquire)) :fixnum))
(def (reset-http-framework-fault-count!) => :void
  (atomic-fxbox-set! *http-framework-faults* 0 (memory-order release)) (void))
(def (%hfw-record-fault! _e)
  (atomic-fxbox-fetch-add! *http-framework-faults* 1 (memory-order relaxed)) (void))
(def (%hfw-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *http-framework-faults* 1 (memory-order relaxed)) #f)

(def %hfw-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;; ============================================================================
;; 1. Pure Lean-Bound Invariant Predicates
;; ============================================================================

;; Rejects path traversal, NUL bytes, backslashes, or embedded query/fragment
;; tokens in the normalized path component (matches Lean `smuggled_path_always_rejected`).
(def (http-framework-path-smuggling? (path : :string)) => :boolean
  (let ((n (string-length path)))
    (if (or (fx= n 0) (not (char=? (string-ref path 0) #\/)))
      #t
      (let lp ((i 0)) => :boolean
        (if (fx>= i n)
          #f
          (let ((c (string-ref path i)))
            (cond
              ((or (char=? c #\nul) (char=? c #\?) (char=? c #\#) (char=? c #\\)) #t)
              ((and (char=? c #\.) (fx< (fx+ i 1) n) (char=? (string-ref path (fx+ i 1)) #\.)) #t)
              (else (lp (fx+ i 1))))))))))

;; Deterministic precedence score matching Lean `routeDispatchPriority`.
(def (http-framework-dispatch-priority (smuggled? : :boolean)
                                       (matched? : :boolean)
                                       (match-kind : :symbol)
                                       (prefix-len : :fixnum)) => :fixnum
  (if (or smuggled? (not matched?))
    0
    (if (eq? match-kind 'exact)
      2000000
      (fx+ 1 (fxmin (fxmax 0 prefix-len) 999999)))))

(defstruct http-route-spec
  (module-id       ;; :symbol — owning module ID
   method          ;; :string — "GET" | "POST" | "PUT" | "DELETE" | "*"
   path            ;; :string — exact path or prefix
   match-kind      ;; :symbol — 'exact | 'prefix
   handler         ;; (lambda (ctx) ...)
   auth-policy     ;; :symbol — 'public | 'admin-bearer
   admission-lane  ;; #f | :symbol
   max-body-bytes) ;; #f | :fixnum
  transparent: #t)

(def (make-http-route (method : :string)
                      (path : :string)
                      (handler : :procedure)
                      module-id: (module-id 'anonymous)
                      match-kind: (match-kind 'exact)
                      auth-policy: (auth-policy 'public)
                      admission-lane: (admission-lane #f)
                      max-body-bytes: (max-body-bytes #f)) => http-route-spec
  (unless (memq match-kind '(exact prefix))
    (error "make-http-route: match-kind must be 'exact or 'prefix" match-kind))
  (unless (memq auth-policy '(public admin-bearer))
    (error "make-http-route: auth-policy must be 'public or 'admin-bearer" auth-policy))
  (make-http-route-spec module-id method path match-kind handler
                        auth-policy admission-lane max-body-bytes))

(def (http-framework-route-conflicts? (a : http-route-spec) (b : http-route-spec)) => :boolean
  (and (eq? (http-route-spec-match-kind a) (http-route-spec-match-kind b))
       (string=? (http-route-spec-path a) (http-route-spec-path b))
       (or (string=? (http-route-spec-method a) (http-route-spec-method b))
           (string=? (http-route-spec-method a) "*")
           (string=? (http-route-spec-method b) "*"))))

(def (http-framework-route-bundle-admissible? (existing : :list)
                                              (mod-id : :symbol)
                                              (incoming : :list)) => :boolean
  (let lp ((xs incoming)) => :boolean
    (if (null? xs)
      #t
      (let ((r (car xs)))
        (if (or (not (http-route-spec? r))
                (not (eq? (http-route-spec-module-id r) mod-id))
                (let ck ((es existing)) => :boolean
                  (cond
                    ((null? es) #f)
                    ((and (not (eq? (http-route-spec-module-id (car es)) mod-id))
                          (http-framework-route-conflicts? (car es) r))
                     #t)
                    (else (ck (cdr es))))))
          #f
          (lp (cdr xs)))))))

;; Uses Gerbil stdlib `:std/string/misc` `string-trim` (zero hand-rolled whitespace loops).
(def (http-framework-bearer-authorized? expected-tok auth-header) => :boolean
  (cond
    ((not (and (string? expected-tok) (fx> (string-length expected-tok) 0))) #t)
    ((not (and (string? auth-header) (fx> (string-length auth-header) 0)))  #f)
    (else
     (let* ((trimmed (string-trim auth-header))
            (n       (string-length trimmed)))
       (if (and (fx>= n 7) (string-ci=? (substring trimmed 0 7) "bearer "))
         (string=? (string-trim (substring trimmed 7 n)) expected-tok)
         (string=? trimmed expected-tok))))))

;; ============================================================================
;; 2. POO Feature Module Mount Descriptor
;; ============================================================================

(defstruct http-module-mount
  (module-id        ;; :symbol
   config-domain    ;; :symbol or list of :symbol
   pull-config      ;; (lambda (dc-rt) mod-cfg)
   build-routes     ;; (lambda (mod-cfg) (list http-route-spec ...))
   on-config-reload ;; #f | (lambda (old-cfg new-cfg) ...)
   on-release)      ;; #f | (lambda (mod-cfg) ...)
  transparent: #t)

(def (make-http-feature-mount (module-id : :symbol)
                                build-routes: (build-routes : :procedure)
                                config-domain: (config-domain 'http-server)
                                pull-config: (pull-config #f)
                                on-config-reload: (on-config-reload #f)
                                on-release: (on-release #f)) => http-module-mount
  (make-http-module-mount
    module-id
    config-domain
    (or pull-config (lambda (_dc-rt) #f))
    build-routes
    on-config-reload
    on-release))

;; ============================================================================
;; 3. Unified Request/Response Context (`http-ctx`) on Gerbil Stdlib
;; ============================================================================

(defstruct http-ctx
  (req          ;; Gerbil `Request` or `#f` for direct raw dispatch
   resp         ;; Gerbil `ResponseHandler` or hermetic response or external sink
   method       ;; :string
   path         ;; :string (URL path without query)
   target       ;; :string (URL path + optional ?query)
   query        ;; :string
   auth-header  ;; :string
   body-box     ;; lazy atomic-box caching UTF-8 body string
   max-body     ;; :fixnum
   writer-box   ;; atomic-box holding active SSE `BufferedWriter`
   ext-send!)   ;; optional `(lambda (status-obj body-or-hash) ...)` override for raw sinks
  transparent: #t)

(def (%strip-query-path (target : :string))
  (let ((n (string-length target)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) (values target ""))
        ((char=? (string-ref target i) #\?)
         (values (substring target 0 i) (substring target (fx+ i 1) n)))
        (else (lp (fx+ i 1)))))))

(def (open-http-ctx req resp (max-body : :fixnum := 33554432)) => http-ctx
  (make-http-ctx
    req
    resp
    (host-http-request-method req)
    (host-http-request-path req)
    (host-http-request-target req)
    (host-http-request-query req)
    (host-http-request-header req "authorization" "")
    (make-atomic-box #f)
    max-body
    (make-atomic-box #f)
    #f))

(def (make-http-raw-ctx (method : :string)
                        (target : :string)
                        (body-utf8 : :string)
                        (auth-header : :string)
                        resp-or-sink
                        max-body: (max-body 33554432)
                        ext-send!: (ext-send! #f)) => http-ctx
  (let-values (((p q) (%strip-query-path target)))
    (make-http-ctx
      #f resp-or-sink method p target q auth-header
      (make-atomic-box body-utf8)
      max-body
      (make-atomic-box #f)
      ext-send!)))

(def (http-ctx-header (ctx : http-ctx) (name : :string) (default-val : :string := "")) => :string
  (let ((req (http-ctx-req ctx)))
    (if req
      (host-http-request-header req name default-val)
      (if (string-ci=? name "authorization")
        (http-ctx-auth-header ctx)
        default-val))))

(def (http-ctx-body-utf8 (ctx : http-ctx)) => :string
  (let* ((bb  (http-ctx-body-box ctx))
         (cur (atomic-box-ref bb (memory-order acquire))))
    (if (string? cur)
      (:- cur :string)
      (let* ((req (http-ctx-req ctx))
             (raw (if req
                    (host-http-request-read-body-utf8 req (http-ctx-max-body ctx))
                    "")))
        (atomic-box-set! bb raw (memory-order release))
        raw))))

;; Uses Gerbil stdlib `:std/string/misc` `string-whitespace?` + `:std/encoding/json` `string->json`.
(def (http-ctx-read-json-strict (ctx : http-ctx))
  (let ((body (http-ctx-body-utf8 ctx)))
    (cond
      ((not (string? body)) #f)
      ((or (fx= (string-length body) 0) (string-whitespace? body)) (make-hash-table))
      (else
       (with-catch
         %hfw-record-fault-false!
         (lambda ()
           (let ((obj (string->json body %hfw-json-read-opts)))
             (if (hash-table? obj) obj #f))))))))

(def (%resolve-status st)
  (cond
    ((fixnum? st) (host-http-status-from-code st))
    ((string? st) (host-http-status-from-string st))
    (else st)))

(def (http-ctx-sse-started? (ctx : http-ctx)) => :boolean
  (if (atomic-box-ref (http-ctx-writer-box ctx) (memory-order acquire)) #t #f))

(def (http-ctx-begin-sse! (ctx : http-ctx))
  (atomic-box-get-or-init!
    (http-ctx-writer-box ctx)
    (lambda ()
      (host-http-response-begin!
        (http-ctx-resp ctx)
        OK
        '(("Content-Type" . "text/event-stream; charset=utf-8")
          ("Cache-Control" . "no-cache")
          ("X-Accel-Buffering" . "no"))))))

(def (http-ctx-send-json! (ctx : http-ctx) status obj) => :void
  (let ((st   (%resolve-status status))
        (ext! (http-ctx-ext-send! ctx)))
    (if ext!
      (ext! st obj)
      (let ((body-u8 (if (string? obj) (string->utf8 obj) (json->u8vector obj))))
        (host-http-response-write!
          (http-ctx-resp ctx)
          st
          '(("Content-Type" . "application/json; charset=utf-8"))
          body-u8))))
  (void))

(def (http-ctx-send-error! (ctx : http-ctx) status (err-code : :string) (detail : :string := "")) => :void
  (let ((payload (if (fx> (string-length detail) 0)
                   (hash ("ok" #f) ("error" err-code) ("detail" detail))
                   (hash ("ok" #f) ("error" err-code)))))
    (http-ctx-send-json! ctx status payload)))

(def (http-ctx-send-sse-json! (ctx : http-ctx) obj) => :void
  (let ((bw      (http-ctx-begin-sse! ctx))
        (payload (string-append "data: " (json->string obj) "\n\n")))
    (host-transport-buffered-writer-write-string-utf8 bw payload)
    (host-transport-buffered-writer-flush! bw))
  (void))

(def (http-ctx-send-sse-delta! (ctx : http-ctx) (req-id : :string) (piece : :string) (model-id : :string)) => :void
  (let ((bw (http-ctx-begin-sse! ctx))
        (ts (now-epoch-s)))
    (let-values (((idx buf) (still-wire-ring-try-borrow-slot! default-sse-wire-ring)))
      (if (fx>= idx 0)
        (unwind-protect
          (let ((len (encode-sse-delta-into! (:- buf :u8vector) 0 #t req-id ts model-id 0 piece)))
            (if (fx>= len 0)
              (host-transport-buffered-writer-write bw (:- buf :u8vector) 0 len)
              (let ((fb (encode-sse-delta-u8 #t req-id ts model-id 0 piece)))
                (host-transport-buffered-writer-write bw fb 0 (u8vector-length fb))))
            (host-transport-buffered-writer-flush! bw))
          (still-wire-ring-release-slot! default-sse-wire-ring idx))
        (let ((fb (encode-sse-delta-u8 #t req-id ts model-id 0 piece)))
          (host-transport-buffered-writer-write bw fb 0 (u8vector-length fb))
          (host-transport-buffered-writer-flush! bw)))))
  (void))

(def (http-ctx-send-sse-reasoning-delta! (ctx : http-ctx) (req-id : :string) (piece : :string) (model-id : :string)) => :void
  (http-ctx-send-sse-json! ctx
    (hash ("id" req-id)
          ("object" "chat.completion.chunk")
          ("created" (now-epoch-s))
          ("model" model-id)
          ("choices" (list (hash ("index" 0)
                                 ("delta" (hash ("reasoning_content" piece)))
                                 ("finish_reason" #!void)))))))

(def (http-ctx-send-sse-done! (ctx : http-ctx)) => :void
  (let ((bw (http-ctx-begin-sse! ctx)))
    (host-transport-buffered-writer-write bw +sse-done-still-u8+ 0 (u8vector-length +sse-done-still-u8+))
    (host-transport-buffered-writer-flush! bw))
  (void))
