;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Byte-Accurate HTTP/1.1 Loopback Framing & Admission Guard
;;; (`server/wire/http-framing.ss`, ADR-0099 ).
;;;
;;; Extracted from `server/delta-strata/rest.ss` for clean Plane-3 modularity:
;;;   - Pure binary `read-u8` / `read-subu8vector` / `write-subu8vector` framing
;;;     with exact multi-byte UTF-8 round-trip fidelity (zero char/byte desync).
;;;   - Fail-closed HTTP `413 Payload Too Large` header & body caps.
;;;   - Single absolute socket read deadline via `input-port-timeout-set!`
;;;     returning fail-closed HTTP `408 Request Timeout` (defeats idle & trickle slowloris).
;;;   - Fail-closed HTTP `400 Bad Request` on invalid `Content-Length` or early TCP FIN
;;;     (`truncated-body`).
;;;   - Mutex-protected active-connection semaphore (`active < max-conns`), returning
;;;     fail-closed HTTP `503 Service Unavailable` (`too-many-connections`) under flood.
;;;   Synchronized with `docs/10-19-users/13.01-openai-wire-and-continuation-sdk.org`
;;;   and `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .o force-object)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :std/encoding/json
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim str-strip-cr)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-transport-open-tcp-server)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-make host-thread-start!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address host-port-close! host-port-read-subu8vector! host-port-write-subu8vector!))

(export +max-rest-header-bytes+
        +max-rest-body-bytes+
        +default-rest-read-timeout-sec+
        +default-rest-max-conns+
        HttpFramingContract.
        http-framing-sealed?
        http-framing-parse-head
        http-framing-admit-conn-cap?
        http-status-reason
        make-http-error-response
        write-http-response!
        start-byte-framed-loopback-server!
        stop-byte-framed-loopback-server!
        loopback-server-stats http-framing-fault-count reset-http-framing-fault-count!)

(def *http-framing-fault-count* (make-atomic-fxbox 0))
(def (http-framing-fault-count) => :fixnum (atomic-fxbox-ref *http-framing-fault-count* (memory-order acquire)))
(def (reset-http-framing-fault-count!) => :void (atomic-fxbox-set! *http-framing-fault-count* 0 (memory-order release)) (void))
(def (%http-framing-record-fault! _e) (atomic-fxbox-fetch-add! *http-framing-fault-count* 1 (memory-order relaxed)) (void))
(def (%http-framing-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *http-framing-fault-count* 1 (memory-order relaxed)) #f)

(def +max-rest-header-bytes+         16384)
(def +max-rest-body-bytes+           (* 1024 1024))
(def +default-rest-read-timeout-sec+ 5.0)
(def +default-rest-max-conns+        64)

(def (%json-encode obj)
  (let ((sp (open-output-string)))
    (write-json sp obj)
    (get-output-string sp)))

(def (http-status-reason (code : :fixnum)) => :string
  (case code
    ((200) "OK")
    ((400) "Bad Request")
    ((403) "Forbidden")
    ((404) "Not Found")
    ((408) "Request Timeout")
    ((409) "Conflict")
    ((410) "Gone")
    ((413) "Payload Too Large")
    ((422) "Unprocessable Entity")
    ((429) "Too Many Requests")
    ((502) "Bad Gateway")
    ((503) "Service Unavailable")
    (else  "Internal Server Error")))

(def (http-framing-admit-conn-cap? (active : :fixnum) (max-conns : :fixnum)) => :boolean
  (and (fx>= max-conns 1)
       (fx>= active 0)
       (fx< active max-conns)))

;; Pure RFC-9112 / ADR-0099 fail-closed HTTP/1.1 header parser & admission guard.
;; Returns `(values ok? code-or-method target-or-reason clen)` where:
;;   - On success: `(values #t method target clen)`
;;   - On reject:  `(values #f http-status-code reason-sym 0)`
(def (http-framing-parse-head (hstr : :string)
                              (max-body : :fixnum := +max-rest-body-bytes+)
                              (preserve-query? : :boolean := #f)
                              (max-hdr : :fixnum := +max-rest-header-bytes+))
  (cond
    ((fx> (string-length hstr) max-hdr)
     (values #f 413 'header-too-large 0))
    ((fx= (string-length hstr) 0)
     (values #f 400 'malformed-request-line 0))
    (else
     (let ((lines (map %trim-cr (%split-ch hstr #\newline))))
       (if (null? lines)
         (values #f 400 'malformed-request-line 0)
         (let ((parts (%split-ch (car lines) #\space)))
           (if (or (fx< (length parts) 2)
                   (fx= (string-length (car parts)) 0)
                   (fx= (string-length (cadr parts)) 0))
             (values #f 400 'malformed-request-line 0)
             (let ((method (car parts))
                   (target (if preserve-query?
                             (cadr parts)
                             (car (%split-ch (cadr parts) #\?))))
                   (clen   0)
                   (cl-seen? #f)
                   (bad-cl? #f)
                   (has-te? #f))
               (for-each
                 (lambda (th)
                   (let ((cp-idx (let lp ((i 0) (n (string-length th)))
                                   (cond ((fx>= i n) #f)
                                         ((char=? (string-ref th i) #\:) i)
                                         (else (lp (fx+ i 1) n))))))
                     (when cp-idx
                       (let ((kn (%ascii-lower (substring th 0 cp-idx)))
                             (kv (%trim-ws (substring th (fx+ cp-idx 1) (string-length th)))))
                         (cond
                          ((string=? kn "content-length")
                           (if cl-seen?
                             (set! bad-cl? #t)
                             (let ((v (string->number kv)))
                               (set! cl-seen? #t)
                               (if (and (integer? v) (exact? v) (>= v 0))
                                 (set! clen v)
                                 (set! bad-cl? #t)))))
                          ((string=? kn "transfer-encoding")
                           (set! has-te? #t)))))))
                 (cdr lines))
               (cond
                 (has-te? (values #f 400 'unsupported-transfer-encoding 0))
                 (bad-cl? (values #f 400 'invalid-content-length 0))
                 ((or (fx< max-body 0) (> clen max-body))
                  (values #f 413 'payload-too-large 0))
                 (else (values #t method target clen)))))))))))

(def (make-http-error-response (code : :fixnum) rsn)
  (values code "application/json"
          (%json-encode (hash ("ok" #f)
                              ("error" (if (symbol? rsn) (symbol->string rsn) rsn))))))

(def (%split-ch (s : :string) (ch : :char))
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((fx>= i n) (reverse (cons (substring s start n) acc)))
       ((char=? (string-ref s i) ch)
        (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
       (else (lp (fx+ i 1) start acc))))))

(def (%trim-cr (s : :string)) => :string (str-strip-cr s))

(def (%ascii-lower (s : :string)) => :string (string-downcase s))

(def (%trim-ws (s : :string)) => :string (str-trim s))

(def (%read-header-bytes conn (max-hdr : :fixnum))
  (let ((buf (make-u8vector max-hdr 0)))
    (let lp ((i 0))
      (if (fx>= i max-hdr)
        'too-large
        (let ((b (read-u8 conn)))
          (cond
           ((eof-object? b) (if (fx= i 0) #f (subu8vector buf 0 i)))
           (else
            (u8vector-set! buf i b)
            (let ((n (fx+ i 1)))
              (cond
               ((and (fx>= n 4)
                     (fx= (u8vector-ref buf (fx- n 4)) 13)
                     (fx= (u8vector-ref buf (fx- n 3)) 10)
                     (fx= (u8vector-ref buf (fx- n 2)) 13)
                     (fx= (u8vector-ref buf (fx- n 1)) 10))
                (subu8vector buf 0 (fx- n 4)))
               ((and (fx>= n 2)
                     (fx= (u8vector-ref buf (fx- n 2)) 10)
                     (fx= (u8vector-ref buf (fx- n 1)) 10))
                (subu8vector buf 0 (fx- n 2)))
               (else (lp n)))))))))))

(def (%read-exact-bytes conn (n : :fixnum)) => :u8vector
  (let ((buf (make-u8vector n 0)))
    (let lp ((off 0))
      (if (fx>= off n)
        buf
        (let ((got (host-port-read-subu8vector! buf off n conn)))
          (if (or (not (integer? got)) (<= got 0))
            (subu8vector buf 0 off)
            (lp (fx+ off got))))))))

(def (write-http-response! conn (code : :fixnum) (ctype : :string) (rbody : :string))
  (let* ((rb (string->bytes rbody))
         (rlen (u8vector-length rb))
         (hb (string->bytes
               (call-with-output-string
                 (lambda (p)
                   (display "HTTP/1.1 " p) (display code p) (display " " p)
                   (display (http-status-reason code) p) (display "\r\nContent-Type: " p)
                   (display ctype p) (display "\r\n" p)
                   (when (string=? ctype "text/event-stream")
                     (display "Cache-Control: no-cache\r\nX-Content-Type-Options: nosniff\r\n" p))
                   (display "Content-Length: " p) (display rlen p)
                   (display "\r\nConnection: close\r\n\r\n" p))))))
    (host-port-write-subu8vector! hb 0 (u8vector-length hb) conn)
    (when (fx> rlen 0)
      (host-port-write-subu8vector! rb 0 rlen conn))
    (force-output conn)))

(def (%bump-stat! bx)
  (atomic-fxbox-fetch-add! bx 1 (memory-order relaxed)))

(def (%serve-conn! conn handler (max-body : :fixnum) rtimeout to408-b trunc400-b
                   (preserve-query? #f))
  (with-catch
    (lambda (e)
      (%http-framing-record-fault! e)
      (display "[http-framing] connection error: " (host-console-error-port))
      (display-exception e (host-console-error-port)))
    (lambda ()
      (let ((timed-out? (make-atomic-fxbox 0)))
        (when (and (real? rtimeout) (> rtimeout 0))
          (input-port-timeout-set! conn rtimeout
            (lambda () (atomic-fxbox-set! timed-out? 1 (memory-order release)) #f)))
        (let ((hb (%read-header-bytes conn +max-rest-header-bytes+)))
          (cond
           ((not (fx= (atomic-fxbox-ref timed-out? (memory-order acquire)) 0))
            (%bump-stat! to408-b)
            (let-values (((c ct b) (make-http-error-response 408 'request-timeout)))
              (write-http-response! conn c ct b)))
           ((eq? hb 'too-large)
            (let-values (((c ct b) (make-http-error-response 413 'header-too-large)))
              (write-http-response! conn c ct b)))
           ((u8vector? hb)
            (let-values (((ok? method-or-code target-or-rsn clen)
                          (http-framing-parse-head (bytes->string hb) max-body preserve-query?)))
              (if (not ok?)
                (let-values (((c ct b) (make-http-error-response method-or-code target-or-rsn)))
                  (write-http-response! conn c ct b))
                (let ((raw (if (fx> clen 0) (%read-exact-bytes conn clen) #u8())))
                  (cond
                   ((not (fx= (atomic-fxbox-ref timed-out? (memory-order acquire)) 0))
                    (%bump-stat! to408-b)
                    (let-values (((c ct b) (make-http-error-response 408 'request-timeout)))
                      (write-http-response! conn c ct b)))
                   ((fx< (u8vector-length raw) clen)
                    (%bump-stat! trunc400-b)
                    (let-values (((c ct b) (make-http-error-response 400 'truncated-body)))
                      (write-http-response! conn c ct b)))
                   (else
                    (let-values (((code ctype rbody)
                                  (with-catch
                                    (lambda (e)
                                      (%http-framing-record-fault! e)
                                      (display "[http-framing] handler error: " (host-console-error-port))
                                      (display-exception e (host-console-error-port))
                                      (make-http-error-response 500 'internal-server-error))
                                    (lambda () (handler method-or-code target-or-rsn (bytes->string raw))))))
                      (write-http-response! conn code ctype rbody))))))))))))))

;; Launch ephemeral `127.0.0.1:0` byte-framed HTTP/1.1 loopback server with
;; fail-closed `408` timeout, `413` body cap, `400` truncation guard, and
;; `503 Service Unavailable` active-connection cap.
;; Handle layout: `#(srv-port port-num stop-atomic-fxbox accept-thread stats-thunk)`.
(def (start-byte-framed-loopback-server! handler
                                         (port : :fixnum := 0)
                                         max-body-bytes: (max-body +max-rest-body-bytes+)
                                         read-timeout-sec: (rtimeout +default-rest-read-timeout-sec+)
                                         max-conns: (max-conns +default-rest-max-conns+)
                                         preserve-query?: (preserve-query? #f))
  (unless (and (fixnum? max-conns) (fx>= max-conns 1))
    (error "start-byte-framed-loopback-server!: max-conns must be >= 1" max-conns))
  (let* ((srv       (host-transport-open-tcp-server (list server-address: (host-default-loopback-address)
                                           port-number: port
                                           reuse-address: #t)))
         (pnum      (socket-info-port-number (tcp-server-socket-info srv)))
         (stopb     (make-atomic-fxbox 0))
         (st-mtx    (make-completion-fifo-gate 'kont-http-framing-stats))
         (active-b  (make-atomic-fxbox 0))
         (peak-b    (make-atomic-fxbox 0))
         (rej503-b  (make-atomic-fxbox 0))
         (to408-b   (make-atomic-fxbox 0))
         (trunc-b   (make-atomic-fxbox 0))
         (release-slot!
           (lambda ()
             (with-completion-fifo-gate st-mtx
               (atomic-fxbox-update! active-b
                 (lambda (cur) (fxmax 0 (fx- cur 1)))))))
         (stats-fn
           (lambda ()
             (let-values (((act pk)
                           (with-completion-fifo-gate st-mtx
                             (values (atomic-fxbox-ref active-b (memory-order acquire))
                                     (atomic-fxbox-ref peak-b (memory-order acquire))))))
               (hash ("active_conns"        act)
                     ("peak_conns"          pk)
                     ("max_conns"           max-conns)
                     ("rejected_503_total"  (atomic-fxbox-ref rej503-b (memory-order acquire)))
                     ("timeout_408_total"   (atomic-fxbox-ref to408-b (memory-order acquire)))
                     ("truncated_400_total" (atomic-fxbox-ref trunc-b (memory-order acquire)))))))
         (thr       (host-thread-start!
                      (host-thread-make
                        (lambda ()
                          (let lp ()
                            (when (fx= (atomic-fxbox-ref stopb (memory-order acquire)) 0)
                              (let ((conn (with-catch %http-framing-record-fault-false! (lambda () (read srv)))))
                                (when (and conn (not (eof-object? conn))
                                           (fx= (atomic-fxbox-ref stopb (memory-order acquire)) 0))
                                  (let ((admitted?
                                          (with-completion-fifo-gate st-mtx
                                            (let ((cur (atomic-fxbox-ref active-b (memory-order acquire))))
                                              (if (fx>= cur max-conns)
                                                #f
                                                (let ((nxt (fx+ cur 1)))
                                                  (atomic-fxbox-set! active-b nxt (memory-order release))
                                                  (when (fx> nxt (atomic-fxbox-ref peak-b (memory-order acquire)))
                                                    (atomic-fxbox-set! peak-b nxt (memory-order release)))
                                                  #t))))))
                                    (if (not admitted?)
                                      (begin
                                        (atomic-fxbox-fetch-add! rej503-b 1 (memory-order relaxed))
                                        (with-catch %http-framing-record-fault!
                                          (lambda ()
                                            (let-values (((c ct b)
                                                          (make-http-error-response 503 'too-many-connections)))
                                              (write-http-response! conn c ct b))
                                            (host-port-close! conn))))
                                      (let ((spawned? #f))
                                        (with-catch
                                          (lambda (_)
                                            (unless spawned?
                                              (with-catch %http-framing-record-fault! (lambda () (host-port-close! conn)))
                                              (release-slot!)))
                                          (lambda ()
                                            (host-thread-start!
                                              (host-thread-make
                                                (lambda ()
                                                  (unwind-protect
                                                    (%serve-conn! conn handler max-body rtimeout
                                                                  to408-b trunc-b
                                                                  preserve-query?)
                                                    (begin
                                                      (with-catch %http-framing-record-fault! (lambda () (host-port-close! conn)))
                                                      (release-slot!))))))
                                            (set! spawned? #t))))))
                                  (lp))))))
                        'delta-strata-rest-accept))))
    (vector srv pnum stopb thr stats-fn)))

(def (stop-byte-framed-loopback-server! handle)
  (let ((srv   (vector-ref handle 0))
        (stopb (vector-ref handle 2)))
    (atomic-fxbox-set! stopb 1 (memory-order release))
    (with-catch %http-framing-record-fault! (lambda () (host-port-close! srv)))
    (void)))

(def (loopback-server-stats handle)
  ((vector-ref handle 4)))

;; Eagerly sealed POO facade for multicore `p8` zero-race HTTP/1.1 framing admission.
(def HttpFramingContract.
  (force-object
    (.o max-header-bytes: +max-rest-header-bytes+
        max-body-bytes:   +max-rest-body-bytes+
        default-max-conns: +default-rest-max-conns+
        parse-head:       http-framing-parse-head
        admit-conn-cap?:  http-framing-admit-conn-cap?
        status-reason:    http-status-reason)))

(def (http-framing-sealed?) => :boolean
  (and (fx= +max-rest-header-bytes+ 16384)
       (fx= +max-rest-body-bytes+ 1048576)
       (and HttpFramingContract. #t)))
