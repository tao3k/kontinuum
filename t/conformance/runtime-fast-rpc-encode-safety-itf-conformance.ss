;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-wire
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode)

(include "conformance-funflow-runner.ss")

(def (%assert-framed-len! tag res expected-payload-len actor-len)
  (cf-assert-true! (string-append tag ":pair") (pair? res))
  (cf-assert-eq!   (string-append tag ":tag")  (car res) 'framed)
  (let ((buf (cdr res)))
    (cf-assert-true! (string-append tag ":u8v") (u8vector? buf))
    ;; Frame = 4B outer length prefix + +frpc-hdr-bytes+ + actor-len + payload-len
    (cf-assert-eq!   (string-append tag ":len")
                     (u8vector-length buf)
                     (fx+ 4 (fx+ +frpc-hdr-bytes+ (fx+ actor-len expected-payload-len))))))

(.def (RuntimeFastRpcEncodeSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-fast-rpc-encode-safety"
  source-path:          "runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode.ss"
  boundary-probe-id:    "runtime-fast-rpc-encode-safety:bounds"
  concurrency-probe-id: "runtime-fast-rpc-encode-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed O(1) 16-opcode LUT & IDWR bounds predicate
    (cf-assert-true!  "encode-sealed" (fast-rpc-encode-sealed?))
    (cf-assert-true!  "op-health"     (fast-rpc-opcode-known? +frpc-op-health+))
    (cf-assert-true!  "op-idwr"       (fast-rpc-opcode-known? +frpc-op-idwr-decide+))
    (cf-assert-false! "op-zero"       (fast-rpc-opcode-known? 0))
    (cf-assert-false! "op-high"       (fast-rpc-opcode-known? 999))
    (cf-assert-false! "op-sym"        (fast-rpc-opcode-known? 'health))
    (cf-assert-true!  "idwr-b-min"    (fast-rpc-idwr-decide-bounds-valid? 2 0 0))
    (cf-assert-true!  "idwr-b-max"    (fast-rpc-idwr-decide-bounds-valid? 20 19 1000))
    (cf-assert-false! "idwr-b-nlo"    (fast-rpc-idwr-decide-bounds-valid? 1 0 500))
    (cf-assert-false! "idwr-b-nhi"    (fast-rpc-idwr-decide-bounds-valid? 21 0 500))
    (cf-assert-false! "idwr-b-sneg"   (fast-rpc-idwr-decide-bounds-valid? 4 -1 500))
    (cf-assert-false! "idwr-b-soob"   (fast-rpc-idwr-decide-bounds-valid? 4 4 500))
    (cf-assert-false! "idwr-b-cneg"   (fast-rpc-idwr-decide-bounds-valid? 4 1 -1))
    (cf-assert-false! "idwr-b-coob"   (fast-rpc-idwr-decide-bounds-valid? 4 1 1001))

    ;; 2. Control & telemetry encoders exact framing
    (%assert-framed-len! "health"     (encode-fast-rpc-health "act" 7) 0 3)
    (%assert-framed-len! "cancel-0"   (encode-fast-rpc-cancel-race "act" 10 "") 10 3)
    (%assert-framed-len! "cancel-1"   (encode-fast-rpc-cancel-race "act" 10 "r123") 14 3)
    (%assert-framed-len! "retract-0"  (encode-fast-rpc-fact-retract "act" #f '()) 2 3)
    (%assert-framed-len! "retract-2"  (encode-fast-rpc-fact-retract "act" #t '("ab" "cde")) 11 3)
    (cf-assert-true! "retract-bad"    (cf-rejects-error? (lambda () (encode-fast-rpc-fact-retract "act" #f '(42)))))
    (%assert-framed-len! "watch-0"    (encode-fast-rpc-watch-probe "act" "") 2 3)
    (%assert-framed-len! "watch-1"    (encode-fast-rpc-watch-probe "act" "key1") 6 3)
    (%assert-framed-len! "ping"       (encode-fast-rpc-step-ping "act" 1 2 3) 24 3)
    (%assert-framed-len! "shm-desc"   (encode-fast-rpc-shm-desc "act" 1 2 3 4 5 6 7 8) +shm-slab-desc-bytes+ 3)
    (%assert-framed-len! "exp-hint"   (encode-fast-rpc-expert-hint "act" "m1" 1 2 3 4 "n12") 23 3)
    (%assert-framed-len! "reply-ok"   (encode-fast-rpc-reply-ok 9 42) 8 0)
    (%assert-framed-len! "reply-err"  (encode-fast-rpc-reply-err 9 500 "fail") 8 0)

    ;; 3. SHM batch encoder + fail-closed count & u64vector length guards
    (let ((u64 (u64vector 11 22 33 44 55 66 77 88)))
      (%assert-framed-len! "shm-batch"
        (encode-fast-rpc-shm-desc-batch "act" 1 2 2 u64)
        (fx+ +shm-batch-hdr-bytes+ (fx* 2 +shm-batch-entry-bytes+)) 3)
      (cf-assert-true! "batch-c0"
        (cf-rejects-error? (lambda () (encode-fast-rpc-shm-desc-batch "act" 1 2 0 u64))))
      (cf-assert-true! "batch-chi"
        (cf-rejects-error? (lambda () (encode-fast-rpc-shm-desc-batch "act" 1 2 (fx+ +shm-max-batch+ 1) u64))))
      (cf-assert-true! "batch-nonu64"
        (cf-rejects-error? (lambda () (encode-fast-rpc-shm-desc-batch "act" 1 2 1 '(1 2 3 4)))))
      (cf-assert-true! "batch-short"
        (cf-rejects-error? (lambda () (encode-fast-rpc-shm-desc-batch "act" 1 2 3 u64)))))

    ;; 4. Offheap hello + Merkle probe + Steal branch + Flight join
    (let ((b32 (make-u8vector 32 7))
          (b31 (make-u8vector 31 7)))
      (%assert-framed-len! "hello-ok"
        (encode-fast-rpc-offheap-hello "act" 1 2 4 b32 '(9000 9001) "127.0.0.1")
        (fx+ 48 (fx+ 4 9)) 3)
      (cf-assert-true! "hello-nonce"
        (cf-rejects-error? (lambda () (encode-fast-rpc-offheap-hello "act" 1 2 4 b31 '() ""))))
      (cf-assert-true! "hello-lanes-neg"
        (cf-rejects-error? (lambda () (encode-fast-rpc-offheap-hello "act" 1 2 -1 b32 '() ""))))
      (cf-assert-true! "hello-port-oob"
        (cf-rejects-error? (lambda () (encode-fast-rpc-offheap-hello "act" 1 2 4 b32 '(70000) ""))))
      (cf-assert-true! "hello-ports-17"
        (cf-rejects-error? (lambda () (encode-fast-rpc-offheap-hello "act" 1 2 4 b32 (make-list 17 8080) ""))))
      (cf-assert-true! "hello-host-256"
        (cf-rejects-error? (lambda () (encode-fast-rpc-offheap-hello "act" 1 2 4 b32 '() (make-string 256 #\a)))))

      (%assert-framed-len! "mkv-0"
        (encode-fast-rpc-merkle-probe "act" b32 10 99)
        +mkv-probe-hdr-bytes+ 3)
      (%assert-framed-len! "mkv-2"
        (encode-fast-rpc-merkle-probe "act" b32 10 99 1 (u32vector 3 5) (make-u8vector 64 9))
        (fx+ +mkv-probe-hdr-bytes+ (fx* 2 +mkv-probe-sample-bytes+)) 3)
      (cf-assert-true! "mkv-bad-root"
        (cf-rejects-error? (lambda () (encode-fast-rpc-merkle-probe "act" b31 10 99))))
      (cf-assert-true! "mkv-bad-idxs"
        (cf-rejects-error? (lambda () (encode-fast-rpc-merkle-probe "act" b32 10 99 0 '(1) (make-u8vector 32 0)))))
      (cf-assert-true! "mkv-short-sh"
        (cf-rejects-error? (lambda () (encode-fast-rpc-merkle-probe "act" b32 10 99 0 (u32vector 1 2) (make-u8vector 32 0)))))

      (%assert-framed-len! "steal-ok"
        (encode-fast-rpc-steal-branch "act" 1 2 3 4 5 6 7 8 9 10 11 b32 12) +bs-wire-bytes+ 3)
      (cf-assert-true! "steal-bad-root"
        (cf-rejects-error? (lambda () (encode-fast-rpc-steal-branch "act" 1 2 3 4 5 6 7 8 9 10 11 b31 12))))

      (%assert-framed-len! "join-ok"
        (encode-fast-rpc-flight-join "act" b32 1 2 3 4 5 6) +sf-wire-bytes+ 3)
      (cf-assert-true! "join-bad-key"
        (cf-rejects-error? (lambda () (encode-fast-rpc-flight-join "act" b31 1 2 3 4 5 6)))))

    ;; 5. Draft graft & IDWR decide fail-closed bounds
    (let ((toks (u32vector 101 202 303)))
      (%assert-framed-len! "dg-auto"
        (encode-fast-rpc-draft-graft "act" 1 2 3 0 1 8 toks)
        (fx+ +dg-hdr-bytes+ 12) 3)
      (let* ((f-exp (encode-fast-rpc-draft-graft "act" 1 2 3 0 1 8 toks 2))
             (buf   (cdr f-exp))
             (blen  (u8vector-length buf)))
        (%assert-framed-len! "dg-explicit" f-exp (fx+ +dg-hdr-bytes+ 8) 3)
        ;; Verify payload token bytes were actually written in the loop (kills fx< -> fx> mutant).
        (cf-assert-eq! "dg-tok0-lo" (u8vector-ref buf (fx- blen 5)) 101)
        (cf-assert-eq! "dg-tok1-lo" (u8vector-ref buf (fx- blen 1)) 202))
      (%assert-framed-len! "dg-empty"
        (encode-fast-rpc-draft-graft "act" 1 2 3 0 1 8 #f 0)
        +dg-hdr-bytes+ 3)
      (cf-assert-true! "dg-non-u32"
        (cf-rejects-error? (lambda () (encode-fast-rpc-draft-graft "act" 1 2 3 0 1 8 '(101)))))
      (cf-assert-true! "dg-short-toks"
        (cf-rejects-error? (lambda () (encode-fast-rpc-draft-graft "act" 1 2 3 0 1 8 toks 4))))
      (cf-assert-true! "dg-nil-toks"
        (cf-rejects-error? (lambda () (encode-fast-rpc-draft-graft "act" 1 2 3 0 1 8 #f 2))))
      (cf-assert-true! "dg-over-max"
        (cf-rejects-error? (lambda () (encode-fast-rpc-draft-graft "act" 1 2 3 0 1 8 toks (fx+ +dg-max-toks+ 1))))))

    (%assert-framed-len! "idwr-ok"
      (encode-fast-rpc-idwr-decide "act" 11 22 4 3 950 1) +idwr-rpc-wire-bytes+ 3)
    (cf-assert-true! "idwr-bad-n"
      (cf-rejects-error? (lambda () (encode-fast-rpc-idwr-decide "act" 11 22 1 0 500 0))))
    (cf-assert-true! "idwr-bad-slot"
      (cf-rejects-error? (lambda () (encode-fast-rpc-idwr-decide "act" 11 22 4 4 500 0))))
    (cf-assert-true! "idwr-bad-conf"
      (cf-rejects-error? (lambda () (encode-fast-rpc-idwr-decide "act" 11 22 4 1 1001 0)))))

  concurrency-worker!:
  (lambda (_tid)
    (let ((b32 (make-u8vector 32 3))
          (toks (u32vector 7 8)))
      (let lp ((i 0))
        (when (fx< i 120)
          (cf-assert-true! "p8-sealed" (fast-rpc-encode-sealed?))
          (let ((f1 (encode-fast-rpc-idwr-decide "w" i 99 4 (fxmodulo i 4) 850 0))
                (f2 (encode-fast-rpc-draft-graft "w" i 1 2 0 0 4 toks 2))
                (f3 (encode-fast-rpc-offheap-hello "w" i 0 2 b32 '(9000) "127.0.0.1")))
            (cf-assert-eq! "p8-f1" (car f1) 'framed)
            (cf-assert-eq! "p8-f2" (car f2) 'framed)
            (cf-assert-eq! "p8-f3" (car f3) 'framed))
          (lp (fx+ i 1))))))

  trace-step-check!:
  (lambda (st idx)
    (let ((op-cnt (hash-ref st "opcodeCount" 0))
          (bad?   (hash-ref st "oobSlotOrShortVecAdmitted" #f))
          (seal?  (hash-ref st "encodeSealed" #f))
          (uns?   (hash-ref st "unsafeObserved" #f)))
      (unless (and (fx= op-cnt 16) (not bad?) seal? (not uns?))
        (error (string-append "fast-rpc-encode invariant violated at step "
                              (number->string idx)))))))

(def (main . args)
  (conformance-funflow-main! RuntimeFastRpcEncodeSafetySpec. args))
