;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/decision-stream/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/decision-stream/types
        :tao3k/kontinuum/server/http-plane/features/decision-stream/objects)

(include "conformance-funflow-runner.ss")

;; Hoisted shared channel for true p8 multicore CAS contention without heap churn.
(def %p8-shared-sse-ch (create-decoupled-sse-channel 32))

(.def (ServerDecisionStreamObjectsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-decision-stream-objects-safety"
  source-path:          "server/http-plane/features/decision-stream/objects.ss"
  boundary-probe-id:    "server-decision-stream-objects-safety:bounds"
  concurrency-probe-id: "server-decision-stream-objects-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state, architecture profile resolution & monotonic vsync bounds
    (cf-assert-true!  "sealed"    (decision-stream-objects-sealed?))
    (cf-assert-true!  "fams-4"    (fx>= (length (registered-model-architecture-families)) 4))
    (cf-assert-eq!    "qwen-eos"  (profile-eos-token-id "qwen35-35b") 151645)
    (cf-assert-eq!    "gemma-eos" (profile-eos-token-id "gemma-4-26b") 1)
    (cf-assert-eq!    "llama-eos" (profile-eos-token-id "llama-4-8b") 128009)
    (cf-assert-eq!    "gen-eos"   (profile-eos-token-id "unknown-v1") -1)
    (cf-assert-eq!    "qwen-thk"  (profile-think-end-token-id 'qwen) 248069)
    (cf-assert-true!  "max-opt"   (fx>= (profile-max-options 'generic) 256))
    (cf-assert-true!  "max-ses"   (fx>  (profile-max-sessions 'generic) 1))
    (cf-assert-true!  "max-tok"   (fx>  (profile-max-chat-tokens 'generic) 1))
    (let-values (((mn mx st) (profile-vsync-bounds 'qwen)))
      (cf-assert-true! "vs-ok"    (decision-stream-vsync-bounds-valid? mn mx st)))
    (cf-assert-false! "vs-inv"    (decision-stream-vsync-bounds-valid? 500 300 1))
    (cf-assert-false! "vs-lo"     (decision-stream-vsync-bounds-valid? 50 300 1))
    (cf-assert-false! "vs-st0"    (decision-stream-vsync-bounds-valid? 100 200 0))
    (cf-assert-true!  "cap-ok"    (decision-stream-channel-capacity-valid? 16))
    (cf-assert-false! "cap-0"     (decision-stream-channel-capacity-valid? 0))
    (cf-assert-false! "cap-big"   (decision-stream-channel-capacity-valid? 2000000))
    (cf-assert-true!  "mk-cap0"   (cf-rejects-error? (lambda () (create-decoupled-sse-channel 0))))

    ;; 2. Wait-free CAS MPSC channel: strict capacity cap, invalid kind reject, exact-once DONE, off-lock trap
    (let ((ch (create-decoupled-sse-channel 2))
          (seen '())
          (done-n 0))
      (cf-assert-true!  "enq-0"   (decoupled-sse-enqueue-chunk! ch 'delta "a"))
      (cf-assert-true!  "enq-1"   (decoupled-sse-enqueue-chunk! ch 'meta "b"))
      (cf-assert-false! "enq-ovf" (decoupled-sse-enqueue-chunk! ch 'delta "c"))
      (cf-assert-false! "enq-bad" (decoupled-sse-enqueue-chunk! ch 'bogus "x"))
      (cf-assert-false! "enq-dn"  (decoupled-sse-enqueue-chunk! ch 'done "forged"))
      (cf-assert-eq!    "wait-rd" (decoupled-sse-wait-next! ch 0.01) 'ready)
      (cf-assert-true!  "fin-1"   (decoupled-sse-finish! ch 'tail))
      (cf-assert-false! "fin-2"   (decoupled-sse-finish! ch 'dup))
      (cf-assert-false! "enq-cl"  (decoupled-sse-enqueue-chunk! ch 'delta "late"))
      (cf-assert-true!  "lock-tr" (cf-rejects-error? (lambda () (decoupled-sse-drain-pending! ch void #t))))
      (let-values (((cnt done?)
                    (decoupled-sse-drain-pending!
                      ch
                      (lambda (c)
                        (if (eq? (decoupled-sse-chunk-kind c) 'done)
                          (set! done-n (fx+ done-n 1))
                          (set! seen (cons (decoupled-sse-chunk-payload c) seen))))
                      #f)))
        (cf-assert-eq!   "dr-cnt" cnt 3)
        (cf-assert-true! "dr-dn"  done?)
        (cf-assert-eq!   "dn-1"   done-n 1)
        (cf-assert-true! "fifo"   (equal? (reverse seen) '("a" "b"))))
      (let ((st (decoupled-sse-channel-stats ch)))
        (cf-assert-eq!   "st-pnd" (cdr (assq 'pending st)) 0)
        (cf-assert-eq!   "st-drp" (cdr (assq 'dropped st)) 4)
        (cf-assert-eq!   "st-lio" (cdr (assq 'lock-held-io st)) 1)
        (cf-assert-eq!   "wt-cl"  (decoupled-sse-wait-next! ch 0.01) 'closed)))

    ;; 3. Drain pending decrements cleanly even if emit-fn raises
    (let ((ch (create-decoupled-sse-channel 4)))
      (cf-assert-true! "ex-enq" (decoupled-sse-enqueue-chunk! ch 'delta "boom"))
      (cf-assert-true! "ex-thr" (cf-rejects-error?
                                  (lambda () (decoupled-sse-drain-pending! ch (lambda (_c) (error "emit-fail")) #f))))
      (cf-assert-eq!   "ex-p0"  (cdr (assq 'pending (decoupled-sse-channel-stats ch))) 0))

    ;; 4. Step-stream execution: normal, zero-delta anti-livelock termination, negative max-steps reject
    (let ((ch1 (create-decoupled-sse-channel 8))
          (ch2 (create-decoupled-sse-channel 8))
          (em1 0) (dn1 0) (dn2 0))
      (cf-assert-true! "neg-ms" (cf-rejects-error?
                                  (lambda () (execute-decoupled-step-stream! ch1 -1 void void void))))
      (let ((s (execute-decoupled-step-stream!
                 ch1 3
                 (lambda (c step) (decoupled-sse-enqueue-chunk! c 'delta step) (values #t #f 1))
                 (lambda (chunk)
                   (if (eq? (decoupled-sse-chunk-kind chunk) 'done)
                     (set! dn1 (fx+ dn1 1))
                     (set! em1 (fx+ em1 1))))
                 (lambda (n) n))))
        (cf-assert-eq! "st1-n" s 3)
        (cf-assert-eq! "st1-e" em1 3)
        (cf-assert-eq! "st1-d" dn1 1))
      ;; Zero-delta with continue?=#t MUST terminate immediately instead of livelocking!
      (let ((s2 (execute-decoupled-step-stream!
                  ch2 10
                  (lambda (_c _step) (values #t #f 0))
                  (lambda (chunk)
                    (when (eq? (decoupled-sse-chunk-kind chunk) 'done)
                      (set! dn2 (fx+ dn2 1))))
                  (lambda (n) n))))
        (cf-assert-eq! "st2-no-ll" s2 0)
        (cf-assert-eq! "st2-done"  dn2 1))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (decision-stream-objects-sealed?))
    (cf-assert-eq!   "p8-qwen"   (profile-eos-token-id 'qwen) 151645)
    ;; Race concurrent CAS enqueues and off-lock drains on hoisted shared channel
    (decoupled-sse-enqueue-chunk! %p8-shared-sse-ch 'delta (fx+ (fx* wid 100) iter))
    (when (fx= (fxmodulo iter 2) 0)
      (decoupled-sse-drain-pending! %p8-shared-sse-ch (lambda (_c) (void)) #f))
    (let ((pnd (cdr (assq 'pending (decoupled-sse-channel-stats %p8-shared-sse-ch)))))
      (cf-assert-true! "p8-cap" (and (fx>= pnd 0) (fx<= pnd 32)))))

  check-state!:
  (lambda (st tag)
    (let ((fams  (cf-state-int  st "builtinFamilyCount"))
          (bad?  (cf-state-bool st "overflowOrLivelockObserved"))
          (seal? (cf-state-bool st "decisionStreamSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":fams") fams 4)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (decision-stream-objects-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerDecisionStreamObjectsSafetySpec. args))
