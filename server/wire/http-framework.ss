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
        (only-in :clan/poo/object .def .o .@ force-object)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-take!)
        (only-in :tao3k/kontinuum/std/protocols/syntax def-feature-assembly)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 Forbidden Not-Found Request-Entity-Too-Large
                 Internal-Server-Error Service-Unavailable
                 host-http-server-make-dynamic-mux host-http-dynamic-mux-set-handler!
                 host-http-server-start! host-http-server-stop!
                 host-http-server-active-connections
                 host-http-response-write!
                 host-transport-localhost4 host-transport-inet-address
                 host-transport-string->address)
        (only-in :tao3k/kontinuum/profiles/config/objects
                 http-server-config-desc
                 http-server-config-desc?
                 http-server-config-desc-listen-host
                 http-server-config-desc-listen-port
                 http-server-config-desc-max-connections
                 http-server-config-desc-request-timeout-s
                 http-server-config-desc-response-timeout-s
                 http-server-config-desc-max-body-bytes
                 http-server-config-proto->desc
                 HttpServerConfigProfile.
                 DefaultConfigInterface.)
        (rename-in :tao3k/kontinuum/runtime/config/features/governed-reload/interface
                   (Feature ConfigGovernedReloadFeature))
        "./http-framework-ctx.ss")

(export
  ;; Re-export pure predicates, route/mount descriptors, `http-ctx`, and fault counters
  (import: "./http-framework-ctx.ss")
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
  http-framework-telemetry)

(def-feature-assembly HttpFrameworkConfigFeatures.
  base: (.o (role := 'server-wire-http-framework))
  enable:
    ((governed-reload ConfigGovernedReloadFeature #t)))

(def %hfw-default-transport-desc
  (http-server-config-proto->desc HttpServerConfigProfile.))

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
