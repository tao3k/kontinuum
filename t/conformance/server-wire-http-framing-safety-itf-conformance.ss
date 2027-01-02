;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/wire/http-framing.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/wire/http-framing)

(include "conformance-funflow-runner.ss")

(.def (ServerWireHttpFramingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-wire-http-framing-safety"
  source-path:          "server/wire/http-framing.ss"
  boundary-probe-id:    "server-wire-http-framing-safety:bounds"
  concurrency-probe-id: "server-wire-http-framing-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO facade & exact framing caps
    (cf-assert-true! "sealed"  (http-framing-sealed?))
    (cf-assert-true! "facade"  (object? HttpFramingContract.))
    (cf-assert-eq!   "hdr-cap" +max-rest-header-bytes+ 16384)
    (cf-assert-eq!   "bdy-cap" +max-rest-body-bytes+ 1048576)
    (cf-assert-eq!   "con-cap" +default-rest-max-conns+ 64)
    (reset-http-framing-fault-count!)
    (cf-assert-eq!   "fc-0"    (http-framing-fault-count) 0)

    ;; 2. O(1) status-reason lookup & error response encoding
    (cf-assert-true! "st-200" (string=? (http-status-reason 200) "OK"))
    (cf-assert-true! "st-400" (string=? (http-status-reason 400) "Bad Request"))
    (cf-assert-true! "st-408" (string=? (http-status-reason 408) "Request Timeout"))
    (cf-assert-true! "st-413" (string=? (http-status-reason 413) "Payload Too Large"))
    (cf-assert-true! "st-503" (string=? (http-status-reason 503) "Service Unavailable"))
    (cf-assert-true! "st-500" (string=? (http-status-reason 599) "Internal Server Error"))
    (let-values (((c ct b) (make-http-error-response 413 'payload-too-large)))
      (cf-assert-eq!   "err-c"  c 413)
      (cf-assert-true! "err-ct" (string=? ct "application/json"))
      (cf-assert-true! "err-b-str" (and (string? b) (fx> (string-length b) 20)))
      (cf-assert-true! "err-rsn"
        (let* ((needle "payload-too-large")
               (hl (string-length b)) (nl (string-length needle)))
          (let lp ((i 0))
            (cond ((fx> (fx+ i nl) hl) #f)
                  ((string=? (substring b i (fx+ i nl)) needle) #t)
                  (else (lp (fx+ i 1))))))))

    ;; 3. Connection cap admission boundary (`active < max-conns` and `max-conns >= 1`)
    (cf-assert-true!  "cap-0"   (http-framing-admit-conn-cap? 0 64))
    (cf-assert-true!  "cap-63"  (http-framing-admit-conn-cap? 63 64))
    (cf-assert-false! "cap-64"  (http-framing-admit-conn-cap? 64 64))
    (cf-assert-false! "cap-neg" (http-framing-admit-conn-cap? -1 64))
    (cf-assert-false! "cap-z"   (http-framing-admit-conn-cap? 0 0))

    ;; 4. Pure RFC-9112 / ADR-0099 fail-closed HTTP/1.1 head parsing
    ;; Valid GET with query stripped vs preserved
    (let-values (((ok? m tgt cl) (http-framing-parse-head "GET /v1/health?x=1 HTTP/1.1\r\nHost: 127.0.0.1" 1024 #f)))
      (cf-assert-true! "get-ok"  ok?)
      (cf-assert-true! "get-m"   (string=? m "GET"))
      (cf-assert-true! "get-t"   (string=? tgt "/v1/health"))
      (cf-assert-eq!   "get-cl"  cl 0))
    (let-values (((ok? _m tgt _cl) (http-framing-parse-head "GET /v1/health?x=1 HTTP/1.1\r\nHost: 127.0.0.1" 1024 #t)))
      (cf-assert-true! "getq-ok" ok?)
      (cf-assert-true! "getq-t"  (string=? tgt "/v1/health?x=1")))
    ;; Valid POST with Content-Length
    (let-values (((ok? m tgt cl) (http-framing-parse-head "POST /v1/chat HTTP/1.1\r\nContent-Length: 42" 1024 #f)))
      (cf-assert-true! "post-ok" ok?)
      (cf-assert-true! "post-m"  (string=? m "POST"))
      (cf-assert-true! "post-t"  (string=? tgt "/v1/chat"))
      (cf-assert-eq!   "post-cl" cl 42))
    ;; Fail-closed 400: empty, malformed request line, Transfer-Encoding smuggling, duplicate/bad Content-Length
    (let-values (((ok? c rsn _cl) (http-framing-parse-head "" 1024 #f)))
      (cf-assert-false! "emp-no" ok?) (cf-assert-eq! "emp-400" c 400) (cf-assert-eq! "emp-r" rsn 'malformed-request-line))
    (let-values (((ok? c rsn _cl) (http-framing-parse-head "GET" 1024 #f)))
      (cf-assert-false! "mal-no" ok?) (cf-assert-eq! "mal-400" c 400) (cf-assert-eq! "mal-r" rsn 'malformed-request-line))
    (let-values (((ok? c rsn _cl) (http-framing-parse-head "POST /x HTTP/1.1\r\nTransfer-Encoding: chunked" 1024 #f)))
      (cf-assert-false! "te-no" ok?) (cf-assert-eq! "te-400" c 400) (cf-assert-eq! "te-r" rsn 'unsupported-transfer-encoding))
    (let-values (((ok? c rsn _cl) (http-framing-parse-head "POST /x HTTP/1.1\r\nContent-Length: 10\r\nContent-Length: 10" 1024 #f)))
      (cf-assert-false! "dup-no" ok?) (cf-assert-eq! "dup-400" c 400) (cf-assert-eq! "dup-r" rsn 'invalid-content-length))
    (let-values (((ok? c rsn _cl) (http-framing-parse-head "POST /x HTTP/1.1\r\nContent-Length: -5" 1024 #f)))
      (cf-assert-false! "neg-no" ok?) (cf-assert-eq! "neg-400" c 400) (cf-assert-eq! "neg-r" rsn 'invalid-content-length))
    (let-values (((ok? c rsn _cl) (http-framing-parse-head "POST /x HTTP/1.1\r\nContent-Length: abc" 1024 #f)))
      (cf-assert-false! "nan-no" ok?) (cf-assert-eq! "nan-400" c 400) (cf-assert-eq! "nan-r" rsn 'invalid-content-length))
    ;; Fail-closed 413: body over cap, negative max-body, header over max-hdr
    (let-values (((ok? c rsn _cl) (http-framing-parse-head "POST /x HTTP/1.1\r\nContent-Length: 2048" 1024 #f)))
      (cf-assert-false! "bdy-no" ok?) (cf-assert-eq! "bdy-413" c 413) (cf-assert-eq! "bdy-r" rsn 'payload-too-large))
    (let-values (((ok? c rsn _cl) (http-framing-parse-head "GET /x HTTP/1.1" -1 #f)))
      (cf-assert-false! "nbdy-no" ok?) (cf-assert-eq! "nbdy-413" c 413) (cf-assert-eq! "nbdy-r" rsn 'payload-too-large))
    (let-values (((ok? c rsn _cl) (http-framing-parse-head "GET /x HTTP/1.1\r\nX-Big: 1234567890" 1024 #f 16)))
      (cf-assert-false! "hdr-no" ok?) (cf-assert-eq! "hdr-413" c 413) (cf-assert-eq! "hdr-r" rsn 'header-too-large))

    ;; 5. Live loopback 127.0.0.1:0 roundtrip verifying peak_conns >= 1 & clean teardown
    (let* ((srv (start-byte-framed-loopback-server!
                  (lambda (_m _t _b) (values 200 "application/json" "{\"ok\":true}"))
                  0 max-body-bytes: 4096 read-timeout-sec: 2.0 max-conns: 4))
           (pnum (vector-ref srv 1)))
      (unwind-protect
        (let ((cli (open-tcp-client (list server-address: "127.0.0.1" port-number: pnum))))
          (unwind-protect
            (begin
              (write-subu8vector (string->bytes "GET /ping HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n") 0 39 cli)
              (force-output cli)
              (let ((buf (make-u8vector 256 0)))
                (let ((got (read-subu8vector buf 0 256 cli)))
                  (cf-assert-true! "loop-resp" (fx> got 10))))
              (let ((st (loopback-server-stats srv)))
                (cf-assert-true! "loop-peak" (fx>= (hash-get st "peak_conns") 1))))
            (close-port cli)))
        (stop-byte-framed-loopback-server! srv))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (http-framing-sealed?))
    (let-values (((ok? _m _t cl) (http-framing-parse-head "POST /v1/chat HTTP/1.1\r\nContent-Length: 16" 1024 #f)))
      (cf-assert-true! "p8-ok" ok?)
      (cf-assert-eq!   "p8-cl" cl 16))
    (cf-assert-true!  "p8-cap-ok" (http-framing-admit-conn-cap? (fxmodulo (fx+ wid iter) 64) 64))
    (cf-assert-false! "p8-cap-hi" (http-framing-admit-conn-cap? 64 64)))

  check-state!:
  (lambda (st tag)
    (let ((mh    (cf-state-int  st "maxHeaderBytes"))
          (mb    (cf-state-int  st "maxBodyBytes"))
          (mc    (cf-state-int  st "maxConns"))
          (ac    (cf-state-int  st "activeConns"))
          (bad?  (cf-state-bool st "smuggleOrCapBreachObserved"))
          (seal? (cf-state-bool st "framingSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":mh") mh 16384)
      (cf-assert-eq!    (string-append tag ":mb") mb 1048576)
      (cf-assert-eq!    (string-append tag ":mc") mc 64)
      (cf-assert-true!  (string-append tag ":ac-bnd") (and (fx>= ac 0) (fx<= ac mc)))
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (http-framing-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerWireHttpFramingSafetySpec. args))
