;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/wire/epistemic-wire-codec.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :std/encoding/json u8vector->json make-JSONReadOptions)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/server/wire/epistemic-wire-codec)

(include "conformance-funflow-runner.ss")

(.def (ServerEpistemicWireCodecSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-epistemic-wire-codec-safety"
  source-path:          "server/wire/epistemic-wire-codec.ss"
  boundary-probe-id:    "server-epistemic-wire-codec-safety:bounds"
  concurrency-probe-id: "server-epistemic-wire-codec-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state, scratch buffer bounds & offset validator
    (cf-assert-true!  "sealed"    (epistemic-wire-codec-sealed?))
    (cf-assert-true!  "cap-0"     (cf-rejects-error? (lambda () (make-epistemic-wire-scratch-u8 0))))
    (let ((buf  (make-epistemic-wire-scratch-u8 2048))
          (tiny (make-u8vector 12 0)))
      (cf-assert-true!  "off-0"   (epistemic-wire-offset-valid? buf 0))
      (cf-assert-true!  "off-end" (epistemic-wire-offset-valid? buf 2048))
      (cf-assert-false! "off-neg" (epistemic-wire-offset-valid? buf -1))
      (cf-assert-false! "off-oob" (epistemic-wire-offset-valid? buf 2049))
      (cf-assert-true!  "rng-ok"  (epistemic-wire-ring-slot-bounds-valid? default-decision-hit-wire-ring 0 256))
      (cf-assert-false! "rng-neg" (epistemic-wire-ring-slot-bounds-valid? default-decision-hit-wire-ring -2 256))
      (cf-assert-false! "rng-len" (epistemic-wire-ring-slot-bounds-valid? default-decision-hit-wire-ring 0 999999))

      ;; 2. Short-circuit JSON & SSE (Chat + Text, escapes, bad offset, tiny overflow)
      (let* ((ans "Quote \"ok\" \\n\t中文")
             (n1  (encode-epistemic-short-circuit-json-into! buf 0 "r1" "m1" #t ans 1700000 1024 3 #t 2 4))
             (u1  (encode-epistemic-short-circuit-json-u8 "r1" "m1" #t ans 1700000 1024 3 #t 2 4))
             (n2  (encode-epistemic-short-circuit-json-into! buf 0 "r2" "m1" #f ans 1700000 1024 3 #f 2 4))
             (u2  (encode-epistemic-short-circuit-json-u8 "r2" "m1" #f ans 1700000 1024 3 #f 2 4))
             (s1  (encode-epistemic-short-circuit-sse-into! buf 0 "r3" "m1" #t ans 1700000 1024 3 #t 2 4))
             (su1 (encode-epistemic-short-circuit-sse-u8 "r3" "m1" #t ans 1700000 1024 3 #t 2 4))
             (s2  (encode-epistemic-short-circuit-sse-into! buf 0 "r4" "m1" #f ans 1700000 1024 3 #f 2 4))
             (su2 (encode-epistemic-short-circuit-sse-u8 "r4" "m1" #f ans 1700000 1024 3 #f 2 4)))
        (cf-assert-eq! "sc-ch-len" n1 (u8vector-length u1))
        (cf-assert-eq! "sc-tx-len" n2 (u8vector-length u2))
        (cf-assert-eq! "sse-ch-ln" s1 (u8vector-length su1))
        (cf-assert-eq! "sse-tx-ln" s2 (u8vector-length su2))
        (let ((j (u8vector->json u1 (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t))))
          (cf-assert-eq! "sc-id"  (hash-ref j "id") "r1")
          (cf-assert-eq! "sc-obj" (hash-ref j "object") "chat.completion"))
        (cf-assert-eq! "sc-neg"  (encode-epistemic-short-circuit-json-into! buf -1 "r1" "m1" #t ans 1 1 1 #t 1 1) -1)
        (cf-assert-eq! "sc-tiny" (encode-epistemic-short-circuit-json-into! tiny 0 "r1" "m1" #t ans 1 1 1 #t 1 1) -1)
        (cf-assert-eq! "sse-neg" (encode-epistemic-short-circuit-sse-into! buf -1 "r1" "m1" #t ans 1 1 1 #t 1 1) -1))

      ;; 3. Control-plane Error & Model-List JSON
      (let ((e1 (encode-openai-error-json-into! buf 0 "bad req" "invalid_request" "400"))
            (eu (encode-openai-error-json-u8 "bad req" "invalid_request" "400"))
            (m1 (encode-openai-model-list-json-into! buf 0 "qwen3" 1700000 "tao3k"))
            (mu (encode-openai-model-list-json-u8 "qwen3" 1700000 "tao3k")))
        (cf-assert-eq! "err-len" e1 (u8vector-length eu))
        (cf-assert-eq! "mod-len" m1 (u8vector-length mu))
        (cf-assert-eq! "err-neg" (encode-openai-error-json-into! buf -1 "x" "y" "z") -1)
        (cf-assert-eq! "mod-neg" (encode-openai-model-list-json-into! buf -1 "x" 1 "y") -1))

      ;; 4. Decision-Hit JSON & Still Wire Ring borrow/release + overflow release
      (let ((d1 (encode-decision-hit-json-into! buf 0 #t "dh1" "m1" "yes" 1700000 1 2 3 "clf" "p1" #t 0 9800 "yes" "s1" "strict"))
            (du (encode-decision-hit-json-u8 #t "dh1" "m1" "yes" 1700000 1 2 3 "clf" "p1" #t 0 9800 "yes" "s1" "strict"))
            (d2 (encode-decision-hit-json-u8 #f "dh2" "m1" "yes" 1700000 1 2 3 "clf" "p1" #f 1 9500 "no" "s2" "strict")))
        (cf-assert-eq!   "dh-len"  d1 (u8vector-length du))
        (cf-assert-true! "dh-tx"   (> (u8vector-length d2) 0))
        (cf-assert-eq!   "dh-neg"  (encode-decision-hit-json-into! buf -1 #t "dh1" "m1" "yes" 1 1 2 3 "c" "p" #t 0 1 "y" "s" "m") -1))
      (let ((ring (still-wire-ring-create 2 2048))
            (small-ring (still-wire-ring-create 2 16)))
        (let-values (((idx dst len)
                      (encode-decision-hit-json-into-ring! ring #t "dh3" "m1" "ok" 1700000 1 1 0 "c" "p" #t 0 9900 "ok" "s" "m")))
          (cf-assert-true! "ring-ok" (and (fx>= idx 0) (u8vector? dst) (fx> len 0)))
          (still-wire-ring-release-slot! ring idx))
        (let-values (((idx dst len)
                      (encode-decision-hit-json-into-ring! small-ring #t "dh4" "m1" "ok" 1700000 1 1 0 "c" "p" #t 0 9900 "ok" "s" "m")))
          (cf-assert-eq!    "ovf-idx" idx -1)
          (cf-assert-false! "ovf-dst" dst)
          (cf-assert-eq!    "ovf-len" len -1)))

      ;; 5. Live Streaming SSE codecs, index guards & fail-closed batch overflow
      (let ((c1 (encode-sse-delta-into! buf 0 #t "r1" 1700000 "m1" 0 "hi"))
            (c2 (encode-sse-delta-into! buf 0 #t "r1" 1700000 #f 0 "hi"))
            (c3 (encode-sse-delta-into! buf 0 #f "r1" 1700000 "m1" 0 "hi"))
            (c4 (encode-sse-delta-into! buf 0 #f "r1" 1700000 #f 0 "hi"))
            (t0 (encode-sse-tool-hdr-into! buf 0 "r1" 1700000 "m1" 0 0 "tc0" "get_weather"))
            (t1 (encode-sse-tool-hdr-into! buf 0 "r1" 1700000 "m1" 0 1 "tc1" "get_time"))
            (ta (encode-sse-tool-arg-into! buf 0 "r1" 1700000 "m1" 0 0 "{\"x\":1}"))
            (m1 (encode-sse-meta-simple-into! buf 0 #t "r1" 1700000 "m1" 0 "stop"))
            (m2 (encode-sse-meta-simple-into! buf 0 #f "r1" 1700000 "m1" 0 "length")))
        (cf-assert-eq! "c1-u8" c1 (u8vector-length (encode-sse-delta-u8 #t "r1" 1700000 "m1" 0 "hi")))
        (cf-assert-eq! "c2-u8" c2 (u8vector-length (encode-sse-delta-u8 #t "r1" 1700000 #f 0 "hi")))
        (cf-assert-eq! "c3-u8" c3 (u8vector-length (encode-sse-delta-u8 #f "r1" 1700000 "m1" 0 "hi")))
        (cf-assert-eq! "c4-u8" c4 (u8vector-length (encode-sse-delta-u8 #f "r1" 1700000 #f 0 "hi")))
        (cf-assert-eq! "t0-u8" t0 (u8vector-length (encode-sse-tool-hdr-u8 "r1" 1700000 "m1" 0 0 "tc0" "get_weather")))
        (cf-assert-eq! "t1-u8" t1 (u8vector-length (encode-sse-tool-hdr-u8 "r1" 1700000 "m1" 0 1 "tc1" "get_time")))
        (cf-assert-eq! "ta-u8" ta (u8vector-length (encode-sse-tool-arg-u8 "r1" 1700000 "m1" 0 0 "{\"x\":1}")))
        (cf-assert-eq! "m1-u8" m1 (u8vector-length (encode-sse-meta-simple-u8 #t "r1" 1700000 "m1" 0 "stop")))
        (cf-assert-eq! "m2-u8" m2 (u8vector-length (encode-sse-meta-simple-u8 #f "r1" 1700000 "m1" 0 "length")))
        (cf-assert-eq! "bad-cidx" (encode-sse-delta-into! buf 0 #t "r1" 1 "m1" -1 "hi") -1)
        (cf-assert-eq! "bad-tidx" (encode-sse-tool-hdr-into! buf 0 "r1" 1 "m1" 0 -1 "t" "f") -1)
        (cf-assert-eq! "bad-aidx" (encode-sse-tool-arg-into! buf 0 "r1" 1 "m1" 0 -1 "a") -1)
        (cf-assert-eq! "bad-midx" (encode-sse-meta-simple-into! buf 0 #t "r1" 1 "m1" -1 "stop") -1)
        ;; Batch encode exact total, zero iters, negative iters & immediate -1 on overflow
        (cf-assert-eq! "bat-4"   (encode-sse-delta-batch! buf 4 #t "r1" 1700000 "m1" 0 "hi") (fx* 4 c1))
        (cf-assert-eq! "bat-0"   (encode-sse-delta-batch! buf 0 #t "r1" 1700000 "m1" 0 "hi") 0)
        (cf-assert-eq! "bat-neg" (encode-sse-delta-batch! buf -1 #t "r1" 1700000 "m1" 0 "hi") -1)
        (cf-assert-eq! "bat-ovf" (encode-sse-delta-batch! tiny 5 #t "r1" 1700000 "m1" 0 "hi") -1))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((buf (make-epistemic-wire-scratch-u8 1024))
           (n   (encode-sse-delta-into! buf 0 #t "p8" (fx+ 1700000 iter) "m" (fxmodulo wid 4) "tok")))
      (cf-assert-true! "p8-sealed" (epistemic-wire-codec-sealed?))
      (cf-assert-true! "p8-pos"    (fx> n 0))
      (cf-assert-eq!   "p8-neg"    (encode-sse-delta-into! buf -1 #t "p8" 1 "m" 0 "tok") -1)))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "codecFamilies"))
          (bad?  (cf-state-bool st "badOffsetOrOverflowAccepted"))
          (seal? (cf-state-bool st "wireCodecSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":families") cnt 6)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (epistemic-wire-codec-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerEpistemicWireCodecSafetySpec. args))
