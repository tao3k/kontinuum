;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.Wire
;;; Feature:   HttpServerFramework
;;;
;;; Pure, Domain-Blind HTTP/1.1 + JSON + SSE Server Framework built natively on
;;; Gerbil Scheme stdlib (`:std/net/http/server` via Tier-1 `HostHttpServerCap.`,
;;; `:std/encoding/json`, `:std/string/misc`, `:std/sync/atomic`, `:std/sync/completion`).
;;;
;;; Proven in `dev/proofs/lean/HttpServerFrameworkAndFeatureConfigDispatchLaw.lean`
;;; and `dev/proofs/quint/http_server_framework_and_feature_config_dispatch_spec.qnt`:
;;;   1. Zero domain/model/session hardcoding: every module pulls its own validated
;;;      configuration from `Runtime.config` (`DynamicConfiguration`) via its POO
;;;      Feature system and mounts declarative routes + `on-config-reload` +
;;;      `on-release` hooks onto the framework's wait-free atomic `ServerMux`.
;;;   2. Native Gerbil HTTP status codes (`status-code->status`, `Status-text`),
;;;      URL path/query parsing (`URL-path`, `URL-query`), and `ServerMux` interface.
;;;   3. Fail-closed route non-aliasing across modules, exact-over-prefix and
;;;      longest-prefix deterministic precedence, and pre-dispatch path-smuggling
;;;      & body-byte ceiling enforcement driven by Dynamic Config (`http-server`).
;;;   4. Strict Drain-Before-Release LIFO idempotent shutdown: stops admitting
;;;      requests (`503`) and drains Gerbil's HTTP server BEFORE invoking mounted
;;;      modules' `on-release` hooks in reverse mount order (each at most once).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw TCP sockets, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/completion
        :std/encoding/json
        (only-in :std/string/misc string-trim string-whitespace?)
        (only-in :clan/poo/object .def .o .@ .has? object? force-object)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-get-or-init! atomic-box-take! atomic-box-update!)
        (only-in :tao3k/kontinuum/std/ops/clock now-epoch-s)
        (only-in :tao3k/kontinuum/std/codec/objects
                 still-wire-ring-try-borrow-slot! still-wire-ring-release-slot!)
        (only-in :tao3k/kontinuum/std/protocols/syntax def-feature-assembly)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 OK Created Accepted No-Content
                 Bad-Request Unauthorized Forbidden Not-Found Method-Not-Allowed
                 Request-Timeout Conflict Gone Request-Entity-Too-Large
                 Unprocessable-Entity Too-Many-Requests
                 Internal-Server-Error Bad-Gateway Service-Unavailable Gateway-Timeout
                 host-http-status-code host-http-status-from-code
                 host-http-status-from-string host-http-status-reason
                 host-http-server-make-dynamic-mux host-http-dynamic-mux-set-handler!
                 host-http-server-start! host-http-server-stop!
                 host-http-server-active-connections
                 host-http-request-method host-http-request-target
                 host-http-request-path host-http-request-query
                 host-http-request-header host-http-request-read-body-utf8
                 host-http-response-write! host-http-response-begin!
                 host-transport-localhost4 host-transport-inet-address
                 host-transport-string->address
                 host-transport-buffered-writer-write
                 host-transport-buffered-writer-write-string-utf8
                 host-transport-buffered-writer-flush!)
        (only-in :tao3k/kontinuum/profiles/config/objects
                 http-server-config-desc
                 http-server-config-desc?
                 http-server-config-desc-listen-host
                 http-server-config-desc-listen-port
                 http-server-config-desc-max-connections
                 http-server-config-desc-request-timeout-s
                 http-server-config-desc-response-timeout-s
                 http-server-config-desc-max-body-bytes
                 http-server-config-desc-max-header-bytes
                 http-server-config-desc-sse-flush-bytes
                 http-server-config-desc-admin-auth-required
                 http-server-config-desc-drain-timeout-s
                 http-server-config-bounds-valid?
                 http-server-config-proto->desc
                 HttpServerConfigProfile.
                 DefaultConfigInterface.)
        (rename-in :tao3k/kontinuum/runtime/config/features/governed-reload/interface
                   (Feature ConfigGovernedReloadFeature))
        (only-in "./epistemic-wire-codec.ss"
                 default-sse-wire-ring encode-sse-delta-into!
                 encode-sse-delta-u8 +sse-done-still-u8+))

(export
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
  http-ctx-send-sse-done!
  ;; Pure domain-blind HTTP Server Framework
  HttpFrameworkConfigFeatures.
  HttpFrameworkServer.
  make-http-framework-server
  http-framework-pull-transport-config
  http-framework-config-desc
  http-framework-config-gen
  http-framework-phase
  http-framework-mounted-ids
  http-framework-mount!
  http-framework-unmount!
  http-framework-sync-config!
  http-framework-dispatch-request!
  http-framework-dispatch-raw!
  http-framework-start!
  http-framework-stop!
  http-framework-telemetry
  http-framework-fault-count
  reset-http-framework-fault-count!)

(def *http-framework-faults* (make-atomic-fxbox 0))
(def (http-framework-fault-count) => :fixnum
  (:- (atomic-fxbox-ref *http-framework-faults* (memory-order acquire)) :fixnum))
(def (reset-http-framework-fault-count!) => :void
  (atomic-fxbox-set! *http-framework-faults* 0 (memory-order release)) (void))
(def (%hfw-record-fault! _e)
  (atomic-fxbox-fetch-add! *http-framework-faults* 1 (memory-order relaxed)) (void))
(def (%hfw-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *http-framework-faults* 1 (memory-order relaxed)) #f)

(def-feature-assembly HttpFrameworkConfigFeatures.
  base: (.o (role := 'server-wire-http-framework))
  enable:
    ((governed-reload ConfigGovernedReloadFeature #t)))

(def %hfw-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def %hfw-default-transport-desc
  (http-server-config-proto->desc HttpServerConfigProfile.))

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

;; ============================================================================
;; 4. Pure Domain-Blind HTTP Server Framework (`HttpFrameworkServer.`)
;; ============================================================================

(defstruct %mounted-entry (mount cfg routes synced-gen) final: #t)
(defstruct %compiled-mux (exact-ht prefixes routes) final: #t)

(def (%hfw-cfg-feature) (.@ HttpFrameworkConfigFeatures. governed-reload))

(def (%hfw-resolve-dc-runtime rt-override)
  (let* ((cfg (%hfw-cfg-feature))
         (rt? (.@ cfg dynamic-config-runtime?))
         (srv ((.@ cfg active-serve-runtime))))
    (cond
      ((rt? rt-override) rt-override)
      ((rt? srv) srv)
      (else ((.@ cfg make-runtime) DefaultConfigInterface.)))))

;; Pull validated `http-server` transport config directly from `Runtime.config`.
(def (http-framework-pull-transport-config (dc-rt #f))
  (let* ((cfg     (%hfw-cfg-feature))
         (rt      (%hfw-resolve-dc-runtime dc-rt))
         (domains ((.@ cfg dynamic-config-domain-ids) rt))
         (has-hs? (and (memq 'http-server domains) #t))
         (gen     (if has-hs? ((.@ cfg dynamic-config-active-gen) rt 'http-server) 1))
         (desc    (and has-hs? ((.@ cfg dynamic-config-active-desc) rt 'http-server))))
    (values (if (http-server-config-desc? desc) desc %hfw-default-transport-desc)
            (if (fixnum? gen) gen 1)
            rt)))

;; Compile active route specs into an immutable wait-free lookup snapshot:
;;   - `exact-ht`: O(1) hash map `"METHOD\x00PATH"` -> `http-route-spec`
;;   - `prefixes`: sorted by descending `(string-length path)` so longest prefix wins!
(def (%compile-mux-table entries) => %compiled-mux
  (let ((all-routes (apply append (map %mounted-entry-routes entries)))
        (exact-ht   (make-hash-table))
        (prefixes   '()))
    (for-each
      (lambda (r)
        (if (eq? (http-route-spec-match-kind r) 'exact)
          (hash-put! exact-ht
                     (string-append (http-route-spec-method r) " " (http-route-spec-path r))
                     r)
          (set! prefixes (cons r prefixes))))
      all-routes)
    ;; Insertion sort by descending prefix length (deterministic longest-prefix first).
    (let ((sorted-pfx
            (let sort-lp ((xs prefixes) (acc '()))
              (if (null? xs)
                acc
                (let ((r (car xs))
                      (rl (string-length (http-route-spec-path (car xs)))))
                  (sort-lp (cdr xs)
                           (let ins ((ys acc))
                             (cond
                               ((null? ys) (list r))
                               ((fx> rl (string-length (http-route-spec-path (car ys))))
                                (cons r ys))
                               (else (cons (car ys) (ins (cdr ys))))))))))))
      (make-%compiled-mux exact-ht sorted-pfx all-routes))))

(def (%match-compiled-route (cmux : %compiled-mux) (method : :string) (path : :string))
  (let ((ht (%compiled-mux-exact-ht cmux)))
    (or (hash-get ht (string-append method " " path))
        (hash-get ht (string-append "* " path))
        (let lp ((xs (%compiled-mux-prefixes cmux)))
          (if (null? xs)
            #f
            (let* ((r  (car xs))
                   (rm (http-route-spec-method r))
                   (rp (http-route-spec-path r)))
              (if (and (or (string=? rm "*") (string=? rm method))
                       (string-prefix? rp path))
                r
                (lp (cdr xs)))))))))

(def (%with-lane-lock! lanes-box (lane-sym : :symbol) thunk)
  (let* ((tail-box
           (let lp ()
             (let* ((cur (atomic-box-ref lanes-box (memory-order acquire)))
                    (hit (assq lane-sym cur)))
               (if hit
                 (cdr hit)
                 (let* ((nb  (make-atomic-box #f))
                        (nxt (cons (cons lane-sym nb) cur)))
                   (if (eq? (atomic-box-compare-and-swap! lanes-box cur nxt (memory-order acquire-release)) cur)
                     nb
                     (lp)))))))
         (my-done (make-completion 'hfw-lane-handoff))
         (prev    (atomic-box-swap! tail-box my-done (memory-order acquire-release))))
    (when (Completion? prev)
      (completion-wait! (:- prev Completion)))
    (unwind-protect
      (thunk)
      (let ((was (atomic-box-compare-and-swap! tail-box my-done #f (memory-order acquire-release))))
        (unless (eq? was my-done)
          (completion-try-post! my-done #t))))))

(.def (HttpFrameworkServer. self)
  role:                  'pure-gerbil-http-framework
  dynamic-config:        #f
  config-desc-box:       #f
  config-gen-box:        #f
  admin-token:           #f
  listen-host-override:  #f
  listen-port-override:  #f
  dispatch-wrapper:      #f
  phase-box:             #f    ;; 'init | 'running | 'stopped
  mounts-box:            #f    ;; LIFO list of `%mounted-entry` (newest at head)
  compiled-mux-box:      #f    ;; `%compiled-mux` wait-free snapshot
  lanes-box:             #f    ;; lock-free alist of `(lane-sym . clh-tail-box)`
  dynamic-mux:           #f    ;; native Gerbil `host-http-dynamic-mux`
  httpd-box:             #f    ;; active Gerbil `:std/net/http/server` instance
  admitted-box:          #f
  rejected-404-box:      #f
  rejected-403-box:      #f
  rejected-413-box:      #f
  rejected-503-box:      #f
  release-calls-box:     #f)

(def (make-http-framework-server
       dynamic-config: (p-dc-override #f)
       admin-token: (p-admin-token #f)
       listen-host: (p-listen-host #f)
       listen-port: (p-listen-port #f)
       dispatch-wrapper: (p-dispatch-wrapper #f))
  (let-values (((desc gen rt) (http-framework-pull-transport-config p-dc-override)))
    (let* ((cfg-b    (make-atomic-box desc))
           (gen-b    (make-atomic-fxbox gen))
           (ph-b     (make-atomic-box 'init))
           (mnt-b    (make-atomic-box '()))
           (cmux-b   (make-atomic-box (%compile-mux-table '())))
           (lanes-b  (make-atomic-box '()))
           (httpd-b  (make-atomic-box #f))
           (adm-b    (make-atomic-fxbox 0))
           (r404-b   (make-atomic-fxbox 0))
           (r403-b   (make-atomic-fxbox 0))
           (r413-b   (make-atomic-fxbox 0))
           (r503-b   (make-atomic-fxbox 0))
           (rel-b    (make-atomic-fxbox 0))
           (dmux     (host-http-server-make-dynamic-mux
                       (lambda (_req resp)
                         (host-http-response-write!
                           resp Service-Unavailable
                           '(("Content-Type" . "application/json; charset=utf-8"))
                           (json->u8vector (hash ("ok" #f) ("error" "server_not_ready")))))))
           (fw
             (.o (:: @ HttpFrameworkServer.)
               dynamic-config:       rt
               config-desc-box:      cfg-b
               config-gen-box:       gen-b
               admin-token:          p-admin-token
               listen-host-override: p-listen-host
               listen-port-override: p-listen-port
               dispatch-wrapper:     p-dispatch-wrapper
               phase-box:            ph-b
               mounts-box:           mnt-b
               compiled-mux-box:     cmux-b
               lanes-box:            lanes-b
               dynamic-mux:          dmux
               httpd-box:            httpd-b
               admitted-box:         adm-b
               rejected-404-box:     r404-b
               rejected-403-box:     r403-b
               rejected-413-box:     r413-b
               rejected-503-box:     r503-b
               release-calls-box:    rel-b)))
      (force-object fw)
      (host-http-dynamic-mux-set-handler!
        dmux
        (lambda (req resp) (http-framework-dispatch-request! fw req resp)))
      fw)))

(def (http-framework-config-desc fw) => http-server-config-desc
  (:- (atomic-box-ref (.@ fw config-desc-box) (memory-order acquire)) http-server-config-desc))

(def (http-framework-config-gen fw) => :fixnum
  (:- (atomic-fxbox-ref (.@ fw config-gen-box) (memory-order acquire)) :fixnum))

(def (http-framework-phase fw) => :symbol
  (:- (atomic-box-ref (.@ fw phase-box) (memory-order acquire)) :symbol))

(def (http-framework-mounted-ids fw) => :list
  (:- (map (lambda (e) (http-module-mount-module-id (%mounted-entry-mount e)))
           (atomic-box-ref (.@ fw mounts-box) (memory-order acquire)))
      :list))

;; Mount a module's POO Feature route bundle onto the framework atomically.
;; Returns `#t` on success, `#f` fail-closed on route conflict or stopped server.
(def (http-framework-mount! fw (mount : http-module-mount)) => :boolean
  (if (eq? (http-framework-phase fw) 'stopped)
    #f
    (let* ((mod-id  (http-module-mount-module-id mount))
           (dc-rt   (.@ fw dynamic-config))
           (gen     (http-framework-config-gen fw))
           (mod-cfg ((http-module-mount-pull-config mount) dc-rt))
           (raw-rts ((http-module-mount-build-routes mount) mod-cfg))
           (routes  (map (lambda (r)
                           (make-http-route-spec
                             mod-id
                             (http-route-spec-method r)
                             (http-route-spec-path r)
                             (http-route-spec-match-kind r)
                             (http-route-spec-handler r)
                             (http-route-spec-auth-policy r)
                             (http-route-spec-admission-lane r)
                             (http-route-spec-max-body-bytes r)))
                         raw-rts))
           (entry   (make-%mounted-entry mount mod-cfg routes gen))
           (mbox    (.@ fw mounts-box)))
      (let lp () => :boolean
        (let* ((cur      (atomic-box-ref mbox (memory-order acquire)))
               (existing (apply append (map %mounted-entry-routes cur))))
          (if (not (http-framework-route-bundle-admissible? existing mod-id routes))
            #f
            (let* ((filtered (filter (lambda (e)
                                       (not (eq? (http-module-mount-module-id (%mounted-entry-mount e)) mod-id)))
                                     cur))
                   (nxt      (cons entry filtered)))
              (if (eq? (atomic-box-compare-and-swap! mbox cur nxt (memory-order acquire-release)) cur)
                (begin
                  (atomic-box-set! (.@ fw compiled-mux-box) (%compile-mux-table nxt) (memory-order release))
                  #t)
                (lp)))))))))

;; Orthogonally unmount `mod-id`, stripping ONLY its routes from `ServerMux`
;; and executing its `on-release` hook exactly once.
(def (http-framework-unmount! fw (mod-id : :symbol)) => :boolean
  (let ((mbox (.@ fw mounts-box)))
    (let lp () => :boolean
      (let* ((cur    (atomic-box-ref mbox (memory-order acquire)))
             (target (let f ((xs cur))
                       (cond
                         ((null? xs) #f)
                         ((eq? (http-module-mount-module-id (%mounted-entry-mount (car xs))) mod-id) (car xs))
                         (else (f (cdr xs)))))))
        (if (not target)
          #f
          (let ((nxt (filter (lambda (e) (not (eq? e target))) cur)))
            (if (eq? (atomic-box-compare-and-swap! mbox cur nxt (memory-order acquire-release)) cur)
              (begin
                (atomic-box-set! (.@ fw compiled-mux-box) (%compile-mux-table nxt) (memory-order release))
                (let ((rel (http-module-mount-on-release (%mounted-entry-mount target))))
                  (when (procedure? rel)
                    (atomic-fxbox-fetch-add! (.@ fw release-calls-box) 1 (memory-order acquire-release))
                    (with-catch %hfw-record-fault!
                      (lambda () (rel (%mounted-entry-cfg target))))))
                #t)
              (lp))))))))

;; Re-pull `http-server` + all mounted modules' configs from `DynamicConfiguration`
;; and atomically publish updated routes + fire `on-config-reload` hooks.
(def (http-framework-sync-config! fw) => :fixnum
  (let-values (((desc gen rt) (http-framework-pull-transport-config (.@ fw dynamic-config))))
    (atomic-box-set! (.@ fw config-desc-box) desc (memory-order release))
    (atomic-fxbox-set! (.@ fw config-gen-box) gen (memory-order release))
    (let* ((mbox (.@ fw mounts-box))
           (cur  (atomic-box-ref mbox (memory-order acquire)))
           (rebuilt
             (map (lambda (e)
                    (let* ((m       (%mounted-entry-mount e))
                           (mod-id  (http-module-mount-module-id m))
                           (old-cfg (%mounted-entry-cfg e))
                           (new-cfg ((http-module-mount-pull-config m) rt))
                           (raw-rts ((http-module-mount-build-routes m) new-cfg))
                           (routes  (map (lambda (r)
                                           (make-http-route-spec
                                             mod-id
                                             (http-route-spec-method r)
                                             (http-route-spec-path r)
                                             (http-route-spec-match-kind r)
                                             (http-route-spec-handler r)
                                             (http-route-spec-auth-policy r)
                                             (http-route-spec-admission-lane r)
                                             (http-route-spec-max-body-bytes r)))
                                         raw-rts))
                           (on-rel  (http-module-mount-on-config-reload m)))
                      (when (procedure? on-rel)
                        (with-catch %hfw-record-fault! (lambda () (on-rel old-cfg new-cfg))))
                      (make-%mounted-entry m new-cfg routes gen)))
                  cur)))
      (atomic-box-set! mbox rebuilt (memory-order release))
      (atomic-box-set! (.@ fw compiled-mux-box) (%compile-mux-table rebuilt) (memory-order release))
      (:- gen :fixnum))))

;; Core framework request pipeline (shared by live Gerbil `:std/net/http/server`
;; and direct raw / hermetic dispatch).
(def (%dispatch-ctx! fw (ctx : http-ctx) (enforce-running? : :boolean)) => :void
  (with-catch
    (lambda (e)
      (%hfw-record-fault! e)
      (unless (http-ctx-sse-started? ctx)
        (with-catch %hfw-record-fault!
          (lambda ()
            (let ((os (open-output-string)))
              (display-exception e os)
              (http-ctx-send-error! ctx Internal-Server-Error "internal_server_error" (get-output-string os)))))))
    (lambda ()
      (let ((phase (http-framework-phase fw)))
        (cond
          ((or (eq? phase 'stopped) (and enforce-running? (not (eq? phase 'running))))
           (atomic-fxbox-fetch-add! (.@ fw rejected-503-box) 1 (memory-order relaxed))
           (http-ctx-send-error! ctx Service-Unavailable "server_unavailable"))
          ((http-framework-path-smuggling? (http-ctx-path ctx))
           (atomic-fxbox-fetch-add! (.@ fw rejected-404-box) 1 (memory-order relaxed))
           (http-ctx-send-error! ctx Not-Found "route_path_smuggling"))
          (else
           (let* ((cmux  (:- (atomic-box-ref (.@ fw compiled-mux-box) (memory-order acquire)) %compiled-mux))
                  (route (%match-compiled-route cmux (http-ctx-method ctx) (http-ctx-path ctx))))
             (if (not route)
               (begin
                 (atomic-fxbox-fetch-add! (.@ fw rejected-404-box) 1 (memory-order relaxed))
                 (http-ctx-send-error! ctx Not-Found "not_found"))
               (let* ((cfg-desc (http-framework-config-desc fw))
                      (cap      (or (http-route-spec-max-body-bytes route)
                                    (http-server-config-desc-max-body-bytes cfg-desc)))
                      (auth-pol (http-route-spec-auth-policy route))
                      (exp-tok  (.@ fw admin-token)))
                 (cond
                   ((and (eq? auth-pol 'admin-bearer)
                         (not (http-framework-bearer-authorized? exp-tok (http-ctx-auth-header ctx))))
                    (atomic-fxbox-fetch-add! (.@ fw rejected-403-box) 1 (memory-order relaxed))
                    (http-ctx-send-error! ctx Forbidden "admin_required"))
                   ((fx> (string-length (http-ctx-body-utf8 ctx)) cap)
                    (atomic-fxbox-fetch-add! (.@ fw rejected-413-box) 1 (memory-order relaxed))
                    (http-ctx-send-error! ctx Request-Entity-Too-Large "payload_too_large"))
                   (else
                    (atomic-fxbox-fetch-add! (.@ fw admitted-box) 1 (memory-order relaxed))
                    (let* ((lane    (http-route-spec-admission-lane route))
                           (handler (http-route-spec-handler route))
                           (run!    (lambda () (handler ctx))))
                      (if lane
                        (%with-lane-lock! (.@ fw lanes-box) lane run!)
                        (run!))))))))))))))

(def (http-framework-dispatch-request! fw req resp) => :void
  (let* ((cfg-desc (http-framework-config-desc fw))
         (max-b    (http-server-config-desc-max-body-bytes cfg-desc))
         (ctx      (open-http-ctx req resp max-b))
         (wrap     (.@ fw dispatch-wrapper)))
    (if (procedure? wrap)
      (wrap (lambda () (%dispatch-ctx! fw ctx #t)) ctx)
      (%dispatch-ctx! fw ctx #t))))

(def (http-framework-dispatch-raw! fw
                                   (method : :string)
                                   (target : :string)
                                   (body-utf8 : :string)
                                   (auth-header : :string)
                                   resp-or-sink
                                   ext-send!: (ext-send! #f)
                                   enforce-running?: (enforce-running? #f)) => :void
  (let* ((cfg-desc (http-framework-config-desc fw))
         (max-b    (http-server-config-desc-max-body-bytes cfg-desc))
         (ctx      (make-http-raw-ctx method target body-utf8 auth-header resp-or-sink
                                      max-body: max-b ext-send!: ext-send!)))
    (%dispatch-ctx! fw ctx enforce-running?)))

;; Start native Gerbil `:std/net/http/server` using validated Dynamic Config bounds.
(def (http-framework-start! fw listen-port: (port-override #f))
  (let* ((desc  (http-framework-config-desc fw))
         (host  (or (.@ fw listen-host-override)
                    (http-server-config-desc-listen-host desc)))
         (port  (or port-override
                    (.@ fw listen-port-override)
                    (http-server-config-desc-listen-port desc)))
         (mcon  (http-server-config-desc-max-connections desc))
         (reqt  (http-server-config-desc-request-timeout-s desc))
         (respt (http-server-config-desc-response-timeout-s desc))
         (addr  (if (or (string=? host "127.0.0.1") (string=? host "localhost"))
                  (host-transport-inet-address host-transport-localhost4 port)
                  (host-transport-string->address (string-append host ":" (number->string port)))))
         (httpd (host-http-server-start!
                  mux: (.@ fw dynamic-mux)
                  listen: (list addr)
                  max-connections: mcon
                  request-timeout-s: reqt
                  response-timeout-s: respt)))
    (atomic-box-set! (.@ fw httpd-box) httpd (memory-order release))
    (atomic-box-set! (.@ fw phase-box) 'running (memory-order release))
    fw))

;; Strict Drain-Before-Release LIFO idempotent shutdown:
;;   1. Flip `phase -> 'stopped` (new requests fail closed with `503`);
;;   2. Stop Gerbil `:std/net/http/server` (drains active HTTP connections);
;;   3. Atomically take remaining mounts and run every `on-release` hook in strict
;;      LIFO order (newest-mounted first), each at most once.
(def (http-framework-stop! fw) => :void
  (let ((prev-phase (atomic-box-swap! (.@ fw phase-box) 'stopped (memory-order acquire-release))))
    (unless (eq? prev-phase 'stopped)
      (let ((httpd (atomic-box-take! (.@ fw httpd-box))))
        (when httpd
          (with-catch %hfw-record-fault! (lambda () (host-http-server-stop! httpd)))))
      (let ((remaining (atomic-box-swap! (.@ fw mounts-box) '() (memory-order acquire-release))))
        (atomic-box-set! (.@ fw compiled-mux-box) (%compile-mux-table '()) (memory-order release))
        (for-each
          (lambda (e)
            (let ((rel (http-module-mount-on-release (%mounted-entry-mount e))))
              (when (procedure? rel)
                (atomic-fxbox-fetch-add! (.@ fw release-calls-box) 1 (memory-order acquire-release))
                (with-catch %hfw-record-fault!
                  (lambda () (rel (%mounted-entry-cfg e)))))))
          remaining))))
  (void))

(def (http-framework-telemetry fw)
  (let ((desc  (http-framework-config-desc fw))
        (httpd (atomic-box-ref (.@ fw httpd-box) (memory-order acquire))))
    (hash ("phase"              (symbol->string (http-framework-phase fw)))
          ("config_gen"         (http-framework-config-gen fw))
          ("listen_port"        (or (.@ fw listen-port-override)
                                    (http-server-config-desc-listen-port desc)))
          ("max_connections"    (http-server-config-desc-max-connections desc))
          ("request_timeout_s"  (http-server-config-desc-request-timeout-s desc))
          ("response_timeout_s" (http-server-config-desc-response-timeout-s desc))
          ("max_body_bytes"     (http-server-config-desc-max-body-bytes desc))
          ("active_connections" (host-http-server-active-connections httpd))
          ("mounted_modules"    (map symbol->string (http-framework-mounted-ids fw)))
          ("admitted"           (atomic-fxbox-ref (.@ fw admitted-box) (memory-order acquire)))
          ("rejected_403"       (atomic-fxbox-ref (.@ fw rejected-403-box) (memory-order acquire)))
          ("rejected_404"       (atomic-fxbox-ref (.@ fw rejected-404-box) (memory-order acquire)))
          ("rejected_413"       (atomic-fxbox-ref (.@ fw rejected-413-box) (memory-order acquire)))
          ("rejected_503"       (atomic-fxbox-ref (.@ fw rejected-503-box) (memory-order acquire)))
          ("release_calls"      (atomic-fxbox-ref (.@ fw release-calls-box) (memory-order acquire)))
          ("faults"             (http-framework-fault-count)))))
