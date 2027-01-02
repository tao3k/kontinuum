;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Host HTTP Server & Host Entropy Capability Ports
;;; (`std/contracts/host-http-port-capability.ss`).
;;;
;;; Completes Kontinuum's 12-Slice Orthogonal Physical-World Port Architecture
;;; alongside `blind-gpu-device-capability.ss`, `host-os-port-capability.ss`,
;;; `host-io-clock-port-capability.ss`, and `host-device-port-capability.ss`:
;;;   11. `HostHttpServerCap.` (`host.http-server`) — HTTP server lifecycle,
;;;       static route mux, quiet log sink, and polymorphic request/response wire
;;;   12. `HostEntropyCap.`    (`host.entropy`)     — OS CSPRNG & deterministic
;;;       seeded hermetic SplitMix64 PRNG
;;;
;;; This module is the SOLE production module across all 8 pure-Scheme planes
;;; permitted to import `:std/net/http/server` or `:std/crypto/random`.
;;; Proven in `dev/proofs/lean/TotalHttpEntropyStorageDecouplingSafety.lean`.
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        :std/interface
        :std/io
        :std/log
        :std/time/timeout
        :std/net/url
        :std/net/http/server
        (only-in :std/crypto/random random-bytes)
        (only-in :clan/poo/object .def .o .@ .mix)
        (rename-in (only-in :clan/poo/type define-type Record element?) (Record PooRecord))
        "types.ss"
        "capability-mop.ss"
        "host-console-port-capability.ss"
        "host-transport-io-port.ss")

(export
  ;; HTTP Status Constants & Native Status Code/Reason Facade
  OK Created Accepted No-Content
  Bad-Request Unauthorized Forbidden Not-Found Method-Not-Allowed
  Request-Timeout Conflict Gone Request-Entity-Too-Large
  Unprocessable-Entity Too-Many-Requests
  Internal-Server-Error Bad-Gateway Service-Unavailable Gateway-Timeout
  host-http-status-code
  host-http-status-reason
  host-http-status-valid?
  host-http-start-bounds-valid?
  host-http-port-sealed?
  host-http-status-from-code
  host-http-status-from-string
  ;; Slice #11: HostHttpServerCap. (`host.http-server`)
  HostHttpServerContract HostHttpServerCap. PosixHostHttpServerCap.
  make-host-http-server-capability
  make-hermetic-host-http-server-capability
  host-http-server-capability?
  register-host-http-server-capability!
  unregister-host-http-server-capability!
  active-host-http-server-capability
  with-host-http-server-capability
  ;; Host HTTP Server Lifecycle & Native Gerbil ServerMux / Wire Facade
  host-http-server-make-static-mux
  host-http-server-make-dynamic-mux
  host-http-dynamic-mux?
  host-http-dynamic-mux-set-handler!
  host-http-server-make-quiet-log-sink
  host-http-server-start!
  host-http-server-stop!
  host-http-server-active-connections
  host-http-request-body host-http-request-method host-http-request-target
  host-http-request-path host-http-request-query
  host-http-request-header host-http-request-read-body-utf8
  host-http-response-write! host-http-response-begin!
  ;; Hermetic HTTP Request / Response / Server Inspection & Dispatch
  make-hermetic-http-request hermetic-http-request?
  hermetic-http-request-method hermetic-http-request-path hermetic-http-request-headers
  make-hermetic-http-response hermetic-http-response?
  hermetic-http-response-status hermetic-http-response-headers
  hermetic-http-response-body hermetic-http-response-body-string
  hermetic-http-mux? hermetic-http-server?
  hermetic-http-server-listen hermetic-http-server-stopped?
  hermetic-http-server-dispatch! hermetic-http-server-active-count
  ;; Network Address Isolation (`:std/net/address` sole port facade)
  Address host-transport-localhost4 host-transport-ip4-address
  host-transport-inet-address host-transport-inet-address-port
  host-transport-string->address host-transport-address->string
  make-hermetic-stream-socket hermetic-stream-socket?
  make-hermetic-server-socket hermetic-server-socket?
  host-transport-socket-reader host-transport-socket-writer
  host-transport-server-socket-accept host-transport-server-socket-address
  host-transport-socket-close!
  ;; Pure-Scheme Hermetic Stream / Buffered I/O & 10 Polymorphic `:std/io` Ops
  make-hermetic-stream-reader hermetic-stream-reader?
  make-hermetic-stream-writer hermetic-stream-writer?
  hermetic-stream-writer-bytes hermetic-stream-writer-closed?
  make-hermetic-buffered-reader hermetic-buffered-reader?
  make-hermetic-buffered-writer hermetic-buffered-writer?
  hermetic-buffered-writer-bytes hermetic-buffered-writer-flushes
  host-transport-reader-read host-transport-writer-write host-transport-writer-close!
  host-transport-open-buffered-reader host-transport-open-buffered-writer
  host-transport-buffered-reader-peek-u8 host-transport-buffered-reader-read-line-utf8
  host-transport-buffered-writer-write host-transport-buffered-writer-write-string-utf8
  host-transport-buffered-writer-flush!
  ;; Slice #12: HostEntropyCap. (`host.entropy`)
  HostEntropyContract HostEntropyCap. OsHostEntropyCap.
  make-host-entropy-capability
  make-hermetic-host-entropy-capability
  host-entropy-capability?
  register-host-entropy-capability!
  unregister-host-entropy-capability!
  active-host-entropy-capability
  with-host-entropy-capability
  host-entropy-bytes)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Shared Lock-Free CAS-COW Helpers ───────────────────────────────────────

(def (%http-cas-update-box! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def Payload-Too-Large    (make-Status 413 "Payload Too Large"))
(def Unprocessable-Entity (make-Status 422 "Unprocessable Entity"))
(def Too-Many-Requests    (make-Status 429 "Too Many Requests"))

(def (host-http-status-code st) => :fixnum
  (cond ((fixnum? st) st) ((Status? st) (:- (Status-code st) :fixnum)) (else 500)))

(def (host-http-status-from-code (code : :fixnum)) => Status
  (cond
    ((or (fx< code 100) (fx> code 599)) Internal-Server-Error)
    ((fx= code 413) Payload-Too-Large)
    ((fx= code 422) Unprocessable-Entity)
    ((fx= code 429) Too-Many-Requests)
    (else
     (:- (with-catch
           (lambda (_e) (make-Status code "Internal Server Error"))
           (lambda () (:- (status-code->status code) Status)))
         Status))))

(def (host-http-status-reason st) => :string
  (cond
    ((Status? st) (:- (Status-text st) :string))
    ((fixnum? st) (:- (Status-text (host-http-status-from-code st)) :string))
    (else (:- (Status-text Internal-Server-Error) :string))))

(def (host-http-status-valid? st) => :boolean
  (let ((c (cond ((fixnum? st) st) ((Status? st) (:- (Status-code st) :fixnum)) (else -1))))
    (and (fx>= c 100) (fx<= c 599))))

(def (host-http-start-bounds-valid? max-conns req-to-s resp-to-s) => :boolean
  (and (fixnum? max-conns) (fx> max-conns 0)
       (real? req-to-s) (finite? req-to-s) (> req-to-s 0)
       (real? resp-to-s) (finite? resp-to-s) (> resp-to-s 0)))

(def +%hermetic-http-plain-hdrs+ '(("Content-Type" . "text/plain")))
(def +%hermetic-http-stopped-u8+ (string->utf8 "hermetic-http-server stopped"))
(def +%hermetic-http-not-found-u8+ (string->utf8 "not found"))

(def (host-http-status-from-string (s : :string)) => Status
  (let ((v (and (fx>= (string-length s) 3) (string->number (substring s 0 3)))))
    (if (and (fixnum? v) (exact? v))
      (host-http-status-from-code (:- v :fixnum))
      Internal-Server-Error)))

;; ── Quiet POSIX HTTP LogSink (Isolated Inside Tier-1 Port) ─────────────────

(defstruct (%posix-quiet-http-sink BasicLogger) () final: #t)

(defmethod {log %posix-quiet-http-sink}
  (lambda (_self record)
    (when (<= (Record-level record) ERROR)
      (host-console-emit-stderr!
        (string-append "[kontinuum-http ERROR] "
                       (with-output-to-string (lambda () (display (Record-msg record))))
                       "\n"))))
  interface: Logger)

(defmethod {start! %posix-quiet-http-sink} void interface: LogSink)
(defmethod {stop! %posix-quiet-http-sink} void interface: LogSink)
(@implement Logger %posix-quiet-http-sink)
(@implement LogSink %posix-quiet-http-sink)

(def (%posix-make-quiet-log-sink)
  (LogSink (make-%posix-quiet-http-sink "/kontinuum/httpd" ERROR)))

;; ── Hermetic HTTP Request, Response, Mux & Server Structures ───────────────

(defstruct %hermetic-http-request (method path headers body-u8) final: #t)

(defstruct %hermetic-http-response (status-box headers-box body-box writer-box) final: #t)

(defstruct hermetic-http-mux (routes route-table) final: #t)

;; Native Gerbil `:std/net/http/server` `ServerMux` implementation backed by a
;; wait-free SRFI-230 `atomic-box` dispatch handler so frameworks can mount,
;; unmount, and reload routes atomically with zero raw sockets or mutexes.
(defstruct host-http-dynamic-mux (handler-box) final: #t)

(defmethod {request-handler host-http-dynamic-mux}
  (lambda (self _req)
    (let ((fn (atomic-box-ref (host-http-dynamic-mux-handler-box self) (memory-order acquire))))
      (new-closure-handler fn)))
  interface: ServerMux)
(@implement ServerMux host-http-dynamic-mux)

(def (host-http-server-make-dynamic-mux (initial-handler : :procedure))
  (make-host-http-dynamic-mux (make-atomic-box initial-handler)))

(def (host-http-dynamic-mux-set-handler! (mux : host-http-dynamic-mux) (handler : :procedure)) => :void
  (atomic-box-set! (host-http-dynamic-mux-handler-box mux) handler (memory-order release))
  (void))

(def (%build-hermetic-route-table routes)
  (let ((ht (make-hash-table)))
    (when (list? routes)
      (for-each (lambda (e)
                  (when (and (pair? e) (string? (car e)) (procedure? (cdr e)))
                    (hash-put! ht (car e) (cdr e))))
                routes))
    ht))

(defstruct hermetic-http-server (id listen mux stopped-box active-box) final: #t)

(def hermetic-http-request? %hermetic-http-request?)
(def hermetic-http-request-method %hermetic-http-request-method)
(def hermetic-http-request-path %hermetic-http-request-path)
(def hermetic-http-request-headers %hermetic-http-request-headers)
(def hermetic-http-response? %hermetic-http-response?)

(def (make-hermetic-http-request (method : :string)
                                 (path : :string)
                                 (body-u8 '#u8())
                                 (headers : :list := '()))
  (let ((u8 (cond
              ((u8vector? body-u8) body-u8)
              ((string? body-u8)   (string->utf8 body-u8))
              (else                '#u8()))))
    (make-%hermetic-http-request method path headers u8)))

(def (make-hermetic-http-response)
  (make-%hermetic-http-response (make-atomic-box #f)
                                (make-atomic-box '())
                                (make-atomic-box '#u8())
                                (make-atomic-box #f)))

(def (hermetic-http-response-status (resp : %hermetic-http-response))
  (atomic-box-ref (%hermetic-http-response-status-box resp) (memory-order acquire)))

(def (hermetic-http-response-headers (resp : %hermetic-http-response)) => :list
  (:- (atomic-box-ref (%hermetic-http-response-headers-box resp) (memory-order acquire)) :list))

(def (hermetic-http-response-body (resp : %hermetic-http-response)) => :u8vector
  (let ((bw (atomic-box-ref (%hermetic-http-response-writer-box resp) (memory-order acquire))))
    (if bw
      (begin
        (BufferedWriter-flush bw)
        (:- (get-memory-output-u8vector bw) :u8vector))
      (:- (atomic-box-ref (%hermetic-http-response-body-box resp) (memory-order acquire)) :u8vector))))

(def (hermetic-http-response-body-string (resp : %hermetic-http-response)) => :string
  (utf8->string (hermetic-http-response-body resp)))

(def (hermetic-http-server-stopped? (srv : hermetic-http-server)) => :boolean
  (fx= (atomic-fxbox-ref (hermetic-http-server-stopped-box srv) (memory-order acquire)) 1))

;; ── Polymorphic HTTP Request / Response Wire Facade ────────────────────────

(def (host-http-request-body req) => BufferedReader
  (if (%hermetic-http-request? req)
    (:- (open-buffered-reader (%hermetic-http-request-body-u8 req)) BufferedReader)
    (:- (Request-body req) BufferedReader)))

(def (host-http-request-method req) => :string
  (if (%hermetic-http-request? req)
    (:- (%hermetic-http-request-method req) :string)
    (:- (Request-method req) :string)))

(def (host-http-request-target req) => :string
  (if (%hermetic-http-request? req)
    (:- (%hermetic-http-request-path req) :string)
    (let* ((u (Request-url req))
           (p (:- (URL-path u) :string))
           (q (URL-query u)))
      (if (and (string? q) (fx> (string-length q) 0))
        (string-append p "?" (:- q :string))
        p))))

(def (host-http-request-path req) => :string
  (if (%hermetic-http-request? req)
    (%hermetic-strip-query (:- (%hermetic-http-request-path req) :string))
    (:- (URL-path (Request-url req)) :string)))

(def (host-http-request-query req) => :string
  (if (%hermetic-http-request? req)
    (let* ((raw (:- (%hermetic-http-request-path req) :string))
           (n   (string-length raw)))
      (let lp ((i 0)) => :string
        (cond ((fx>= i n) "")
              ((char=? (string-ref raw i) #\?) (substring raw (fx+ i 1) n))
              (else (lp (fx+ i 1))))))
    (let ((q (URL-query (Request-url req))))
      (if (string? q) (:- q :string) ""))))

(def (host-http-request-header req (name : :string) (default-val : :string := "")) => :string
  (let ((hdrs (if (%hermetic-http-request? req)
                (%hermetic-http-request-headers req)
                (Request-headers req))))
    (let lp ((xs hdrs))
      (cond
        ((null? xs) default-val)
        ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) name) (string? (cdar xs)))
         (:- (cdar xs) :string))
        (else (lp (cdr xs)))))))

(def (host-http-request-read-body-utf8 req (max-bytes : :fixnum := 16777216)) => :string
  (let ((br  (host-http-request-body req))
        (cap (fx+ (fxmax 0 max-bytes) 1))
        (buf (make-u8vector 4096 0)))
    (let lp ((chunks '()) (total 0))
      (if (fx>= total cap)
        (utf8->string (apply u8vector-append (reverse chunks)))
        (let* ((want (fxmin 4096 (fx- cap total)))
               (n    (BufferedReader-read br buf 0 want 0)))
          (if (or (not (fixnum? n)) (fx<= n 0))
            (if (null? chunks) "" (utf8->string (apply u8vector-append (reverse chunks))))
            (lp (cons (subu8vector buf 0 n) chunks) (fx+ total n))))))))

(def (host-http-response-write! resp status (headers : :list) (body-u8 : :u8vector)) => :void
  (if (%hermetic-http-response? resp)
    (begin
      (atomic-box-set! (%hermetic-http-response-status-box resp) status (memory-order release))
      (atomic-box-set! (%hermetic-http-response-headers-box resp) headers (memory-order release))
      (atomic-box-set! (%hermetic-http-response-body-box resp) body-u8 (memory-order release))
      (void))
    (ResponseHandler-write! resp status headers body-u8)))

(def (host-http-response-begin! resp status (headers : :list)) => BufferedWriter
  (if (%hermetic-http-response? resp)
    (let ((bw (open-buffered-writer #f)))
      (atomic-box-set! (%hermetic-http-response-status-box resp) status (memory-order release))
      (atomic-box-set! (%hermetic-http-response-headers-box resp) headers (memory-order release))
      (atomic-box-set! (%hermetic-http-response-writer-box resp) bw (memory-order release))
      (:- bw BufferedWriter))
    (:- (ResponseHandler-begin! resp status headers) BufferedWriter)))

;; ── 11. HostHttpServerCap. (`host.http-server`) ────────────────────────────

(define-type HostHttpServerContract
  (.mix (PooRecord make-static-mux:     [ProcedureType]
                   make-quiet-log-sink: [ProcedureType]
                   start-server!:       [ProcedureType]
                   stop-server!:        [ProcedureType])
        CapabilitySliceContract))

(.def (HostHttpServerCap. self [CapabilitySliceBase.])
  feature-name: 'host-http-server-capability
  slice-name:   'host.http-server
  .contract:    HostHttpServerContract)

(def (%posix-http-make-static-mux (routes : :list))
  (let lp ((xs routes) (args '()))
    (if (null? xs)
      (apply new-static-mux (reverse args))
      (let ((entry (car xs)))
        (if (and (pair? entry) (eq? (car entry) 'rest) (pair? (cdr entry)))
          (lp (cdr xs)
              (cons (new-closure-handler (cddr entry))
                    (cons (cadr entry) (cons rest: args))))
          (lp (cdr xs)
              (cons (new-closure-handler (cdr entry))
                    (cons (car entry) (cons path: args)))))))))

(def (%posix-http-start-server! mux listen log-sink max-conns req-to-s resp-to-s)
  (let* ((resolved-mux (if (host-http-dynamic-mux? mux) (ServerMux mux) mux))
         (httpd (new-http-server
                  (ServerConfig
                    mux: resolved-mux
                    log: (or log-sink (%posix-make-quiet-log-sink))
                    listen: listen
                    max-connections: max-conns
                    request-timeout: (IOTimeout req-to-s)
                    response-timeout: (IOTimeout resp-to-s)))))
    (Server-start! httpd)
    httpd))

(def (%posix-http-stop-server! httpd)
  (when httpd
    (Server-stop! httpd))
  (void))

(.def (PosixHostHttpServerCap. self [HostHttpServerCap.])
  provider-id:         'posix-host-http-server
  registered?:         #t
  make-static-mux:     %posix-http-make-static-mux
  make-quiet-log-sink: %posix-make-quiet-log-sink
  start-server!:       %posix-http-start-server!
  stop-server!:        %posix-http-stop-server!)

(def (make-host-http-server-capability (id : :symbol)
                                       (%mk-mux #f)
                                       (%mk-log #f)
                                       (%start! #f)
                                       (%stop! #f))
  (when (or (and %mk-mux (not (procedure? %mk-mux)))
            (and %mk-log (not (procedure? %mk-log)))
            (and %start! (not (procedure? %start!)))
            (and %stop!  (not (procedure? %stop!))))
    (error "make-host-http-server-capability: overrides must be procedures"))
  (materialize-capability-slice!
    (.mix (.o provider-id:         id
              registered?:         #t
              make-static-mux:     (or %mk-mux %posix-http-make-static-mux)
              make-quiet-log-sink: (or %mk-log %posix-make-quiet-log-sink)
              start-server!:       (or %start! %posix-http-start-server!)
              stop-server!:        (or %stop! %posix-http-stop-server!))
          HostHttpServerCap.)))

(def (%alist-remove-id xs target-id)
  (let lp ((cur xs) (acc '()))
    (if (null? cur)
      (reverse acc)
      (if (fx= (caar cur) target-id)
        (lp (cdr cur) acc)
        (lp (cdr cur) (cons (car cur) acc))))))

(def (make-hermetic-host-http-server-capability)
  (let ((next-id-box (make-atomic-fxbox 1))
        (servers-box (make-atomic-box '()))
        (active-box  (make-atomic-fxbox 0)))
    (materialize-capability-slice!
      (.mix (.o provider-id: 'hermetic-host-http-server
                registered?: #t
                active-servers-box: active-box
                registry-box: servers-box
                make-static-mux:
                  (lambda (routes)
                    (let ((rs (if (list? routes) routes '())))
                      (hermetic-http-mux rs (%build-hermetic-route-table rs))))
                make-quiet-log-sink:
                  (lambda ()
                    (vector 'hermetic-http-log-sink))
                start-server!:
                  (lambda (mux listen _log _max-conns _req-to-s _resp-to-s)
                    (let* ((sid (atomic-fxbox-fetch-add! next-id-box 1 (memory-order acquire-release)))
                           (srv (hermetic-http-server
                                  sid listen mux (make-atomic-fxbox 0) active-box)))
                      (atomic-fxbox-fetch-add! active-box 1 (memory-order acquire-release))
                      (%http-cas-update-box! servers-box (lambda (xs) (cons (cons sid srv) xs)))
                      srv))
                stop-server!:
                  (lambda (srv)
                    (when (hermetic-http-server? srv)
                      (let ((sbox (hermetic-http-server-stopped-box srv)))
                        (when (fx= (atomic-fxbox-compare-and-swap! sbox 0 1 (memory-order acquire-release)) 0)
                          (atomic-fxbox-fetch-sub! (hermetic-http-server-active-box srv) 1 (memory-order acquire-release))
                          (let ((sid (hermetic-http-server-id srv)))
                            (%http-cas-update-box! servers-box (lambda (xs) (%alist-remove-id xs sid)))))))
                    (void)))
            HostHttpServerCap.))))

(def (hermetic-http-server-active-count cap) => :fixnum
  (:- (atomic-fxbox-ref (.@ cap active-servers-box) (memory-order acquire)) :fixnum))

(def (%hermetic-strip-query (target : :string)) => :string
  (let ((n (string-length target)))
    (let lp ((i 0))
      (cond ((fx>= i n) target)
            ((char=? (string-ref target i) #\?) (substring target 0 i))
            (else (lp (fx+ i 1)))))))

(def (%hermetic-route-handler (routes : :list) (req-path : :string))
  (or (let exact ((xs routes))
        (cond ((null? xs) #f)
              ((and (pair? (car xs)) (string? (caar xs)) (string=? (caar xs) req-path)) (cdar xs))
              (else (exact (cdr xs)))))
      (let rest-lp ((xs routes))
        (cond ((null? xs) #f)
              ((and (pair? (car xs)) (eq? (caar xs) 'rest) (pair? (cdar xs)))
               (let* ((pfx (cadar xs))
                      (pl  (string-length pfx))
                      (p/  (if (or (fx= pl 0) (char=? (string-ref pfx (fx- pl 1)) #\/)) pfx (string-append pfx "/"))))
                 (if (or (string=? req-path pfx) (string-prefix? p/ req-path))
                   (cddar xs)
                   (rest-lp (cdr xs)))))
              (else (rest-lp (cdr xs)))))))

(def (hermetic-http-server-dispatch! (srv : hermetic-http-server)
                                     (method : :string)
                                     (path : :string)
                                     (body-u8 '#u8())
                                     (headers : :list := '()))
  => %hermetic-http-response
  (let ((resp (make-hermetic-http-response)))
    (cond
      ((hermetic-http-server-stopped? srv)
       (host-http-response-write! resp Service-Unavailable
                                  +%hermetic-http-plain-hdrs+
                                  +%hermetic-http-stopped-u8+)
       resp)
      (else
       (let* ((mux     (hermetic-http-server-mux srv))
              (clean-p (%hermetic-strip-query path))
              (handler (cond
                         ((host-http-dynamic-mux? mux)
                          (atomic-box-ref (host-http-dynamic-mux-handler-box mux) (memory-order acquire)))
                         ((hermetic-http-mux? mux)
                          (or (hash-get (hermetic-http-mux-route-table mux) clean-p)
                              (%hermetic-route-handler (hermetic-http-mux-routes mux) clean-p)))
                         (else #f))))
         (if (not handler)
           (begin
             (host-http-response-write! resp Not-Found
                                        +%hermetic-http-plain-hdrs+
                                        +%hermetic-http-not-found-u8+)
             resp)
           (let ((req (make-hermetic-http-request method path body-u8 headers)))
             (handler req resp)
             resp)))))))

(def (host-http-server-capability? x) => :boolean
  (capability-slice-instance? x HostHttpServerCap.))

(def (register-host-http-server-capability! cap)
  (register-capability-slice! 'host.http-server cap))
(def (unregister-host-http-server-capability!)
  (unregister-capability-slice! 'host.http-server))
(def (active-host-http-server-capability)
  (or (active-capability-slice 'host.http-server) PosixHostHttpServerCap.))
(def (with-host-http-server-capability cap thunk)
  (with-capability-slice 'host.http-server cap thunk))

(def (host-http-server-make-static-mux (routes : :list))
  ((.@ (active-host-http-server-capability) make-static-mux) routes))

(def (host-http-server-make-quiet-log-sink)
  ((.@ (active-host-http-server-capability) make-quiet-log-sink)))

(def (host-http-server-start! mux: mux
                              listen: listen
                              log: (log-sink #f)
                              max-connections: (max-conns 512)
                              request-timeout-s: (req-to-s 30)
                              response-timeout-s: (resp-to-s 300))
  (unless (host-http-start-bounds-valid? max-conns req-to-s resp-to-s)
    (error "host-http-server-start!: invalid connection or timeout bounds" max-conns req-to-s resp-to-s))
  ((.@ (active-host-http-server-capability) start-server!)
   mux listen log-sink max-conns req-to-s resp-to-s))

(def (host-http-server-stop! httpd) => :void
  ((.@ (active-host-http-server-capability) stop-server!) httpd)
  (void))

(def (host-http-server-active-connections httpd) => :fixnum
  (cond
    ((not httpd) 0)
    ((hermetic-http-server? httpd)
     (if (hermetic-http-server-stopped? httpd) 0 1))
    ((Server? httpd)
     (:- (Server-active-connections httpd) :fixnum))
    (else 0)))

;; ── 12. HostEntropyCap. (`host.entropy`) ───────────────────────────────────

(define-type HostEntropyContract
  (.mix (PooRecord draw-bytes: [ProcedureType])
        CapabilitySliceContract))

(.def (HostEntropyCap. self [CapabilitySliceBase.])
  feature-name: 'host-entropy-capability
  slice-name:   'host.entropy
  .contract:    HostEntropyContract)

(def (%os-entropy-draw-bytes (len : :fixnum)) => :u8vector
  (if (fx<= len 0)
    (make-u8vector 0)
    (:- (random-bytes len) :u8vector)))

(.def (OsHostEntropyCap. self [HostEntropyCap.])
  provider-id: 'os-host-entropy
  registered?: #t
  draw-bytes:  %os-entropy-draw-bytes)

(def (make-host-entropy-capability (id : :symbol) (%draw #f))
  (when (and %draw (not (procedure? %draw)))
    (error "make-host-entropy-capability: draw-bytes must be a procedure"))
  (materialize-capability-slice!
    (.mix (.o provider-id: id
              registered?: #t
              draw-bytes:  (or %draw %os-entropy-draw-bytes))
          HostEntropyCap.)))

(def +entropy-u64-mask+ #xffffffffffffffff)
(def +entropy-sm64-gamma+ #x9e3779b97f4a7c15)

(def (%entropy-splitmix64-step (z0 : :integer)) => :integer
  (let* ((s  (bitwise-and (+ z0 +entropy-sm64-gamma+) +entropy-u64-mask+))
         (z1 (bitwise-and (* (bitwise-xor s (arithmetic-shift s -30)) #xbf58476d1ce4e5b9) +entropy-u64-mask+))
         (z2 (bitwise-and (* (bitwise-xor z1 (arithmetic-shift z1 -27)) #x94d049bb133111eb) +entropy-u64-mask+)))
    (bitwise-xor z2 (arithmetic-shift z2 -31))))

(def (make-hermetic-host-entropy-capability (seed : :integer := #x517cc1b727220a95))
  (let ((st-box (make-atomic-box (bitwise-and seed +entropy-u64-mask+))))
    (materialize-capability-slice!
      (.mix (.o provider-id: 'hermetic-host-entropy
                registered?: #t
                entropy-state-box: st-box
                draw-bytes:
                  (lambda (len)
                    (let ((n (if (and (fixnum? len) (fx> len 0)) (:- len :fixnum) 0)))
                      (if (fx= n 0)
                        (make-u8vector 0)
                        (let* ((words (fxquotient (fx+ n 7) 8))
                               (base-s
                                 (let lp ()
                                   (let* ((old (:- (atomic-box-ref st-box (memory-order acquire)) :integer))
                                          (nxt (bitwise-and (+ old (* words +entropy-sm64-gamma+)) +entropy-u64-mask+)))
                                     (if (eq? (atomic-box-compare-and-swap! st-box old nxt (memory-order acquire-release)) old)
                                       old
                                       (lp)))))
                               (out (make-u8vector n 0)))
                          (let lp ((i 0) (cur base-s))
                            (when (fx< i n)
                              (let* ((w   (%entropy-splitmix64-step cur))
                                     (nxt (bitwise-and (+ cur +entropy-sm64-gamma+) +entropy-u64-mask+)))
                                (let blp ((b 0))
                                  (when (and (fx< b 8) (fx< (fx+ i b) n))
                                    (u8vector-set! out (fx+ i b)
                                                   (:- (bitwise-and (arithmetic-shift w (fx* -8 b)) #xff) :fixnum))
                                    (blp (fx+ b 1))))
                                (lp (fx+ i 8) nxt))))
                          out)))))
            HostEntropyCap.))))

(def (host-entropy-capability? x) => :boolean
  (capability-slice-instance? x HostEntropyCap.))

(def (register-host-entropy-capability! cap)
  (register-capability-slice! 'host.entropy cap))
(def (unregister-host-entropy-capability!)
  (unregister-capability-slice! 'host.entropy))
(def (active-host-entropy-capability)
  (or (active-capability-slice 'host.entropy) OsHostEntropyCap.))
(def (with-host-entropy-capability cap thunk)
  (with-capability-slice 'host.entropy cap thunk))

(def (host-entropy-bytes (len : :fixnum)) => :u8vector
  (:- ((.@ (active-host-entropy-capability) draw-bytes) len) :u8vector))

(def (host-http-port-sealed?) => :boolean
  (and (host-http-server-capability? PosixHostHttpServerCap.)
       (host-entropy-capability? OsHostEntropyCap.)
       (host-http-status-valid? OK)
       (not (host-http-status-valid? 99))
       (host-http-start-bounds-valid? 64 10 30)
       (not (host-http-start-bounds-valid? 0 10 30))))

(materialize-capability-slice! HostHttpServerContract)
(materialize-capability-slice! HostEntropyContract)
(materialize-capability-slice! HostHttpServerCap.)
(materialize-capability-slice! PosixHostHttpServerCap.)
(materialize-capability-slice! HostEntropyCap.)
(materialize-capability-slice! OsHostEntropyCap.)
(element? HostHttpServerContract PosixHostHttpServerCap.)
(element? HostEntropyContract OsHostEntropyCap.)
(with-host-http-server-capability PosixHostHttpServerCap. void)
(with-host-entropy-capability OsHostEntropyCap. void)
