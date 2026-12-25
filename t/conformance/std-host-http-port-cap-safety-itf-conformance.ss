;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/host-http-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/io
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/host-http-port-capability)

(include "conformance-funflow-runner.ss")

(def %p8-shared-ecap (make-hermetic-host-entropy-capability #x517cc1b727220a95))

(.def (StdHostHttpPortCapSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-host-http-port-cap-safety"
  source-path:          "std/contracts/host-http-port-capability.ss"
  boundary-probe-id:    "std-host-http-port-cap-safety:bounds"
  concurrency-probe-id: "std-host-http-port-cap-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state, status codes & start bounds
    (cf-assert-true!  "sealed"   (host-http-port-sealed?))
    (cf-assert-eq!    "code-ok"  (host-http-status-code OK) 200)
    (cf-assert-eq!    "code-fx"  (host-http-status-code 404) 404)
    (cf-assert-eq!    "code-fb"  (host-http-status-code 'unknown) 500)
    (cf-assert-true!  "st-200"   (host-http-status-valid? OK))
    (cf-assert-true!  "st-599"   (host-http-status-valid? 599))
    (cf-assert-false! "st-99"    (host-http-status-valid? 99))
    (cf-assert-false! "st-600"   (host-http-status-valid? 600))
    (cf-assert-false! "st-sym"   (host-http-status-valid? 'bad))
    (cf-assert-true!  "sb-ok"    (host-http-start-bounds-valid? 64 10 30))
    (cf-assert-false! "sb-mc0"   (host-http-start-bounds-valid? 0 10 30))
    (cf-assert-false! "sb-rt0"   (host-http-start-bounds-valid? 64 0 30))
    (cf-assert-false! "sb-nan"   (host-http-start-bounds-valid? 64 +nan.0 30))
    (cf-assert-false! "sb-rsp0"  (host-http-start-bounds-valid? 64 10 -1))

    ;; 2. Constructor override fail-closed checks
    (cf-assert-true! "mk-http-bad"
      (cf-rejects-error? (lambda () (make-host-http-server-capability 'bad 'not-a-proc))))
    (cf-assert-true! "mk-ent-bad"
      (cf-rejects-error? (lambda () (make-host-entropy-capability 'bad 42))))
    (let ((custom-h (make-host-http-server-capability 'custom-h))
          (custom-e (make-host-entropy-capability 'custom-e)))
      (cf-assert-true! "cust-h" (host-http-server-capability? custom-h))
      (cf-assert-true! "cust-e" (host-entropy-capability? custom-e)))

    ;; 3. Hermetic HTTP server lifecycle, O(1) mux dispatch, streaming, invalid bounds & idempotent stop
    (let ((hcap (make-hermetic-host-http-server-capability)))
      (with-host-http-server-capability hcap
        (lambda ()
          (let* ((mux (host-http-server-make-static-mux
                        (list
                          (cons "/ok"
                                (lambda (req resp)
                                  (let ((br (host-http-request-body req)))
                                    (cf-assert-eq! "req-m" (hermetic-http-request-method req) "POST")
                                    (cf-assert-eq! "req-p" (hermetic-http-request-path req) "/ok")
                                    (cf-assert-true! "req-br" (BufferedReader? br))
                                    (host-http-response-write! resp OK '(("X-Test" . "1")) (string->utf8 "pong")))))
                          (cons "/stream"
                                (lambda (_req resp)
                                  (let ((bw (host-http-response-begin! resp Created '())))
                                    (BufferedWriter-write-string-utf8 bw "chunk-1")))))))
                 (sink (host-http-server-make-quiet-log-sink)))
            (cf-assert-true! "mux-is"  (hermetic-http-mux? mux))
            (cf-assert-true! "sink-v"  (vector? sink))
            (cf-assert-true! "bad-st"
              (cf-rejects-error?
                (lambda () (host-http-server-start! mux: mux listen: '("127.0.0.1:0") max-connections: 0))))
            (let ((srv (host-http-server-start! mux: mux listen: '("127.0.0.1:0")
                                                log: sink max-connections: 16
                                                request-timeout-s: 5 response-timeout-s: 15)))
              (cf-assert-true!  "srv-is" (hermetic-http-server? srv))
              (cf-assert-false! "srv-up" (hermetic-http-server-stopped? srv))
              (cf-assert-eq!    "srv-ac" (hermetic-http-server-active-count hcap) 1)
              (let ((r1 (hermetic-http-server-dispatch! srv "POST" "/ok" "hello" '(("A" . "B"))))
                    (r2 (hermetic-http-server-dispatch! srv "GET" "/stream"))
                    (r3 (hermetic-http-server-dispatch! srv "GET" "/missing")))
                (cf-assert-eq! "r1-st" (host-http-status-code (hermetic-http-response-status r1)) 200)
                (cf-assert-eq! "r1-bd" (hermetic-http-response-body-string r1) "pong")
                (cf-assert-eq! "r1-hd" (hermetic-http-response-headers r1) '(("X-Test" . "1")))
                (cf-assert-eq! "r2-st" (host-http-status-code (hermetic-http-response-status r2)) 201)
                (cf-assert-eq! "r2-bd" (hermetic-http-response-body-string r2) "chunk-1")
                (cf-assert-eq! "r3-st" (host-http-status-code (hermetic-http-response-status r3)) 404))
              (host-http-server-stop! srv)
              (host-http-server-stop! srv)
              (cf-assert-true! "srv-dn" (hermetic-http-server-stopped? srv))
              (cf-assert-eq!   "srv-a0" (hermetic-http-server-active-count hcap) 0)
              (let ((r4 (hermetic-http-server-dispatch! srv "GET" "/ok")))
                (cf-assert-eq! "r4-503" (host-http-status-code (hermetic-http-response-status r4)) 503)))))))

    ;; 4. Hermetic Entropy SplitMix64 determinism & Address helpers
    (let ((e1 (make-hermetic-host-entropy-capability #x12345678))
          (e2 (make-hermetic-host-entropy-capability #x12345678)))
      (let ((a (with-host-entropy-capability e1 (lambda () (host-entropy-bytes 24))))
            (b (with-host-entropy-capability e2 (lambda () (host-entropy-bytes 24))))
            (z (with-host-entropy-capability e1 (lambda () (host-entropy-bytes 0)))))
        (cf-assert-eq! "ent-len" (u8vector-length a) 24)
        (cf-assert-eq! "ent-eq"  a b)
        (cf-assert-eq! "ent-z"   (u8vector-length z) 0)))
    (let* ((addr (host-transport-inet-address host-transport-localhost4 8080))
           (s    (host-transport-address->string addr))
           (rt   (host-transport-string->address s)))
      (cf-assert-eq! "addr-p" (host-transport-inet-address-port rt) 8080))

    ;; 5. Hermetic Stream/Buffered I/O bounds checking & closed-reader/writer fail-closed
    (let* ((rdr (make-hermetic-stream-reader (string->utf8 "line1\r\nline2\n")))
           (br  (host-transport-open-buffered-reader rdr))
           (wtr (make-hermetic-stream-writer))
           (bw  (host-transport-open-buffered-writer wtr))
           (tmp (make-u8vector 4 0)))
      (cf-assert-true! "br-is"  (hermetic-buffered-reader? br))
      (cf-assert-true! "bw-is"  (hermetic-buffered-writer? bw))
      ;; Out-of-bounds read/write slice returns 0 fail-closed
      (cf-assert-eq! "rd-neg"   (host-transport-reader-read rdr tmp -1 2) 0)
      (cf-assert-eq! "rd-oob"   (host-transport-reader-read rdr tmp 0 9) 0)
      (cf-assert-eq! "wr-neg"   (host-transport-writer-write wtr tmp -1 2) 0)
      (cf-assert-eq! "wr-oob"   (host-transport-writer-write wtr tmp 0 9) 0)
      (cf-assert-eq! "peek-l"   (host-transport-buffered-reader-peek-u8 br) (char->integer #\l))
      (cf-assert-eq! "line-1"   (host-transport-buffered-reader-read-line-utf8 br) "line1")
      (cf-assert-eq! "line-2"   (host-transport-buffered-reader-read-line-utf8 br) "line2")
      (cf-assert-true! "eof-1"  (eof-object? (host-transport-buffered-reader-peek-u8 br)))
      (cf-assert-true! "eof-2"  (eof-object? (host-transport-buffered-reader-read-line-utf8 br)))
      (cf-assert-eq! "bw-str"   (host-transport-buffered-writer-write-string-utf8 bw "abc") 3)
      (host-transport-buffered-writer-flush! bw)
      (cf-assert-eq! "bw-fl"    (hermetic-buffered-writer-flushes bw) 1)
      (cf-assert-eq! "bw-by"    (utf8->string (hermetic-buffered-writer-bytes bw)) "abc")
      (host-transport-writer-close! wtr)
      (cf-assert-true! "w-cl"   (hermetic-stream-writer-closed? wtr))
      (cf-assert-eq! "w-after"  (host-transport-buffered-writer-write-string-utf8 bw "zzz") 0)
      ;; Hermetic sockets
      (let* ((ss (make-hermetic-stream-socket rdr wtr))
             (sv (make-hermetic-server-socket "127.0.0.1:0" (lambda () ss))))
        (cf-assert-true! "ss-is" (hermetic-stream-socket? ss))
        (cf-assert-true! "sv-is" (hermetic-server-socket? sv))
        (cf-assert-eq!   "sv-ad" (host-transport-server-socket-address sv) "127.0.0.1:0")
        (cf-assert-true! "sv-ac" (eq? (host-transport-server-socket-accept sv) ss))
        (cf-assert-true! "ss-rd" (eq? (host-transport-socket-reader ss) rdr))
        (cf-assert-true! "ss-wr" (eq? (host-transport-socket-writer ss) wtr))
        (host-transport-socket-close! ss)
        (host-transport-socket-close! sv))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((u8 (with-host-entropy-capability %p8-shared-ecap (lambda () (host-entropy-bytes 16))))
           (br (make-hermetic-buffered-reader (string->utf8 "alpha\nbeta"))))
      (cf-assert-true! "p8-sealed" (host-http-port-sealed?))
      (cf-assert-eq!   "p8-ent"    (u8vector-length u8) 16)
      (cf-assert-eq!   "p8-line"   (host-transport-buffered-reader-read-line-utf8 br) "alpha")))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "sliceCount"))
          (bad?  (cf-state-bool st "badBoundsOrClosedReadAdmitted"))
          (seal? (cf-state-bool st "hostHttpPortSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":slices") cnt 2)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (host-http-port-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdHostHttpPortCapSafetySpec. args))
