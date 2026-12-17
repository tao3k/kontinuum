;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/host-endpoints-and-paths-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (HostEndpointsAndBytePortSpec. @ ConformanceFunflowSpec.)
  target-name:          "host-endpoints-and-paths-capability-confinement-and-byte-port-safety"
  source-path:          "std/contracts/host-endpoints-and-paths-capability.ss"
  boundary-probe-id:    "host-endpoints-and-paths-capability-confinement-and-byte-port-safety:bounds"
  concurrency-probe-id: "host-endpoints-and-paths-capability-confinement-and-byte-port-safety:p8-storm"
  attack-probe-id:      "host-endpoints-and-paths-capability-confinement-and-byte-port-safety:attack:traversal-or-oob-slice"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((blen   (cf-jint (cf-jref st "bufLen")))
           (cpos   (cf-jint (cf-jref st "cursorPos")))
           (closed (cf-jbool (cf-jref st "portClosed")))
           (port   (make-hermetic-byte-port (make-u8vector blen 65))))
      (cf-assert-eq! "replay-seek" (host-port-input-byte-position! port cpos) cpos)
      (cf-assert-eq! "replay-pos" (hermetic-byte-port-position port) cpos)
      (when closed
        (host-port-close! port)
        (cf-assert-true! "replay-closed" (hermetic-byte-port-closed? port))
        (cf-assert-eq! "replay-closed-read-0"
          (host-port-read-subu8vector! (make-u8vector 4 0) 0 4 port) 0))))

  boundary-check!:
  (lambda ()
    ;; 1. Path traversal, NUL, and backslash confinement
    (cf-assert-true! "rel-ok-simple" (host-rel-subpath-safe? "formal-cas/v1"))
    (cf-assert-true! "rel-ok-dotdot-name" (host-rel-subpath-safe? "model..v2/weights"))
    (cf-assert-true! "rel-ok-empty" (host-rel-subpath-safe? ""))
    (cf-assert-false! "rel-bad-nonstring" (host-rel-subpath-safe? 42))
    (cf-assert-false! "rel-bad-dotdot" (host-rel-subpath-safe? ".."))
    (cf-assert-false! "rel-bad-prefix-dotdot" (host-rel-subpath-safe? "../etc/passwd"))
    (cf-assert-false! "rel-bad-mid-dotdot" (host-rel-subpath-safe? "models/../../etc/passwd"))
    (cf-assert-false! "rel-bad-suffix-dotdot" (host-rel-subpath-safe? "models/.."))
    (cf-assert-false! "rel-bad-nul" (host-rel-subpath-safe? (string #\a #\nul #\b)))
    (cf-assert-false! "rel-bad-backslash" (host-rel-subpath-safe? "models\\evil"))

    ;; 2. Scoped hermetic host-endpoints-and-paths capability + empty-string rejection
    (let ((cap (make-hermetic-host-endpoints-and-paths-capability
                 'wave38-hermetic
                 loopback: "127.0.0.1"
                 cache-root: "/v/cache/"
                 build-runtime-root: "/v/rt"
                 models-root: "/v/models"
                 c-compiler: "/v/cc"
                 shell-executable: "/v/sh"
                 ps-executable: "/v/ps")))
      (cf-assert-true! "cap-inst" (host-endpoints-and-paths-capability? cap))
      (with-host-endpoints-and-paths-capability cap
        (lambda ()
          (cf-assert-true! "loopback-def" (string=? (host-default-loopback-address) "127.0.0.1"))
          (cf-assert-true! "loopback-v4" (host-loopback-address? "127.0.0.1"))
          (cf-assert-true! "loopback-lh" (host-loopback-address? "localhost"))
          (cf-assert-true! "loopback-v6" (host-loopback-address? "::1"))
          (cf-assert-false! "loopback-ext" (host-loopback-address? "10.0.0.1"))
          (cf-assert-true! "cache-sub-slash" (string=? (host-cache-subpath "/formal-cas") "/v/cache/formal-cas"))
          (cf-assert-true! "cache-sub-empty" (string=? (host-cache-subpath "") "/v/cache/"))
          (cf-assert-true! "rt-sub" (string=? (host-build-runtime-subpath "worker") "/v/rt/worker"))
          (cf-assert-true! "model-dir" (string=? (host-model-dir-for-id "Qwen4-35B") "/v/models/Qwen4-35B"))
          (cf-assert-true! "cc-str" (string=? (host-default-c-compiler) "/v/cc"))
          (cf-assert-true! "sh-str" (string=? (host-default-shell-executable) "/v/sh"))
          (cf-assert-true! "ps-str" (string=? (host-default-ps-executable) "/v/ps"))
          (cf-assert-rejects! "cache-traversal-rejected" (lambda () (host-cache-subpath "../secret")))
          (cf-assert-rejects! "model-traversal-rejected" (lambda () (host-model-dir-for-id "a/../../b")))))
      (cf-assert-true! "query-count-pos" (fx>= (hermetic-host-endpoints-and-paths-query-count cap) 10)))
    (cf-assert-rejects! "hermetic-empty-cc-rejected"
      (lambda () (make-hermetic-host-endpoints-and-paths-capability 'bad c-compiler: "")))

    ;; 3. Hermetic byte port: exact read/write/seek/close + pre-CAS OOB slice bounds
    (let* ((p   (make-hermetic-byte-port (u8vector 10 20 30 40)))
           (dst (make-u8vector 4 0)))
      (cf-assert-true! "port-pred" (hermetic-byte-port? p))
      (cf-assert-eq! "read-2" (host-port-read-subu8vector! dst 0 2 p) 2)
      (cf-assert-eq! "read-b0" (u8vector-ref dst 0) 10)
      (cf-assert-eq! "read-b1" (u8vector-ref dst 1) 20)
      (cf-assert-eq! "pos-after-read" (hermetic-byte-port-position p) 2)
      ;; OOB slice bounds rejected WITHOUT advancing cursor
      (cf-assert-rejects! "read-neg-start" (lambda () (host-port-read-subu8vector! dst -1 2 p)))
      (cf-assert-rejects! "read-inverted" (lambda () (host-port-read-subu8vector! dst 3 2 p)))
      (cf-assert-rejects! "read-oob-end" (lambda () (host-port-read-subu8vector! dst 0 5 p)))
      (cf-assert-eq! "pos-uncorrupted-after-oob" (hermetic-byte-port-position p) 2)
      ;; Write appends atomically & validates bounds
      (cf-assert-eq! "write-2" (host-port-write-subu8vector! (u8vector 50 60) 0 2 p) 2)
      (cf-assert-eq! "len-after-write" (u8vector-length (hermetic-byte-port-bytes p)) 6)
      (cf-assert-rejects! "write-oob" (lambda () (host-port-write-subu8vector! (u8vector 1 2) 0 3 p)))
      ;; Seek clamps negative and huge integers safely
      (cf-assert-eq! "seek-neg" (host-port-input-byte-position! p -10) 0)
      (cf-assert-eq! "seek-huge" (host-port-input-byte-position! p 999999999999999999999) 6)
      ;; Close blocks further reads, writes, and seeks
      (host-port-close-output! p)
      (cf-assert-true! "port-closed" (hermetic-byte-port-closed? p))
      (cf-assert-eq! "closed-read-0" (host-port-read-subu8vector! dst 0 2 p) 0)
      (cf-assert-eq! "closed-write-0" (host-port-write-subu8vector! (u8vector 7) 0 1 p) 0)
      (cf-assert-rejects! "closed-seek-rejected" (lambda () (host-port-input-byte-position! p 0)))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((p   (make-hermetic-byte-port (u8vector 1 2 3 4)))
           (dst (make-u8vector 2 0))
           (cap (make-hermetic-host-endpoints-and-paths-capability 'w-cap)))
      (with-host-endpoints-and-paths-capability cap
        (lambda ()
          (cf-assert-true! "w-sub"
            (string=? (host-cache-subpath (string-append "k" (number->string tid)))
                      (string-append "/hermetic/cache/k" (number->string tid))))))
      (cf-assert-eq! "w-write" (host-port-write-subu8vector! (u8vector (fxmodulo iter 256)) 0 1 p) 1)
      (cf-assert-eq! "w-read" (host-port-read-subu8vector! dst 0 2 p) 2)
      (host-port-close-input! p)
      (cf-assert-true! "w-closed" (hermetic-byte-port-closed? p))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((blen (cf-jint (cf-jref final-st "bufLen")))
           (cpos (cf-jint (cf-jref final-st "cursorPos")))
           (port (make-hermetic-byte-port (make-u8vector blen 7)))
           (buf  (make-u8vector blen 0)))
      (cf-assert-false! "attack-traversal-unsafe" (host-rel-subpath-safe? "../../etc/passwd"))
      (cf-assert-rejects! "attack-cache-traversal" (lambda () (host-cache-subpath "../../etc/passwd")))
      (cf-assert-rejects! "attack-oob-read" (lambda () (host-port-read-subu8vector! buf 0 cpos port)))
      (host-port-close! port)
      (cf-assert-rejects! "attack-closed-seek" (lambda () (host-port-input-byte-position! port 1))))))

(def (main . args)
  (conformance-funflow-main! HostEndpointsAndBytePortSpec. args))
