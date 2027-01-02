;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/escalation-stream/objects.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/decision-stream/types
        :tao3k/kontinuum/server/http-plane/features/decision-stream/objects
        :tao3k/kontinuum/server/http-plane/features/escalation-stream/types
        :tao3k/kontinuum/server/http-plane/features/escalation-stream/objects)

(include "conformance-funflow-runner.ss")

;; Hoisted shared lock-free span drain for true p8 multicore CAS contention.
(def %p8-shared-span-drain (create-lock-free-span-drain 64))

(.def (ServerEscalationStreamObjectsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-escalation-stream-objects-safety"
  source-path:          "server/http-plane/features/escalation-stream/objects.ss"
  boundary-probe-id:    "server-escalation-stream-objects-safety:bounds"
  concurrency-probe-id: "server-escalation-stream-objects-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state, policy/capacity validators, tier label portability & mixin
    (cf-assert-true!  "sealed"  (escalation-stream-objects-sealed?))
    (cf-assert-true!  "pol-ok"  (escalation-stream-policy-valid? UnifiedEscalationStreamPolicy.))
    (cf-assert-false! "pol-ms0" (escalation-stream-policy-valid?
                                  (.o max-slice-tokens: 0 max-escalation-tokens: 16 default-max-buffered: 64)))
    (cf-assert-false! "pol-inv" (escalation-stream-policy-valid?
                                  (.o max-slice-tokens: 8 max-escalation-tokens: 4 default-max-buffered: 64)))
    (cf-assert-false! "pol-mb"  (escalation-stream-policy-valid?
                                  (.o max-slice-tokens: 4 max-escalation-tokens: 16 default-max-buffered: 8)))
    (cf-assert-false! "pol-non" (escalation-stream-policy-valid? 'bad))
    (cf-assert-true!  "cap-16"  (span-drain-capacity-valid? 16))
    (cf-assert-false! "cap-15"  (span-drain-capacity-valid? 15))
    (cf-assert-true!  "mk-15"   (cf-rejects-error? (lambda () (create-lock-free-span-drain 15))))
    (cf-assert-true!  "lbl-ae"  (equal? (resolve-decision-tier-label #t #f 'cuda) "l2-autoregressive-escalated"))
    (cf-assert-true!  "lbl-es"  (equal? (resolve-decision-tier-label #f #t 'cuda) "l2-escalate"))
    (cf-assert-true!  "lbl-cu"  (equal? (resolve-decision-tier-label #f #f 'cuda) "l1-cuda-decision-head"))
    (cf-assert-true!  "lbl-em"  (equal? (resolve-decision-tier-label #f #f "") "l1-device-decision-head"))
    (cf-assert-true!  "lbl-fl"  (equal? (resolve-decision-tier-label #f #f #f) "l1-device-decision-head"))
    (cf-assert-true!  "enable"  (object? (EnableEscalationStream (.o))))

    ;; 2. Off-lock L2 escalation: normal bounded slices + off-lock emit/tail + fail-closed guards
    (let ((lock-held? #f)
          (lock-io-errs 0)
          (emitted 0)
          (tail-runs 0))
      (let-values (((ptoks saved steps ch)
                    (execute-off-lock-l2-escalation!
                      (lambda (th)
                        (set! lock-held? #t)
                        (unwind-protect (th) (set! lock-held? #f)))
                      (lambda () (values 12 6 6))
                      (lambda (channel cur-step slice-lim)
                        (let ((n (fxmin slice-lim 2)))
                          (let lp ((k 0 :- :fixnum))
                            (when (fx< k n)
                              (decoupled-sse-enqueue-chunk! channel 'delta (fx+ cur-step k))
                              (lp (fx+ k 1))))
                          (values #t #f n)))
                      (lambda (chunk)
                        (when lock-held? (set! lock-io-errs (fx+ lock-io-errs 1)))
                        (unless (eq? (decoupled-sse-chunk-kind chunk) 'done)
                          (set! emitted (fx+ emitted 1))))
                      (lambda ()
                        (when lock-held? (set! lock-io-errs (fx+ lock-io-errs 1)))
                        (set! tail-runs (fx+ tail-runs 1))))))
        (cf-assert-eq!   "esc-pt"  ptoks 12)
        (cf-assert-eq!   "esc-sv"  saved 6)
        (cf-assert-eq!   "esc-st"  steps 6)
        (cf-assert-eq!   "esc-em"  emitted 6)
        (cf-assert-eq!   "esc-tl"  tail-runs 1)
        (cf-assert-eq!   "esc-lio" lock-io-errs 0)
        (cf-assert-true! "esc-cl"  (decoupled-sse-channel-closed? ch))))

    ;; Reject bad policy, negative begin bounds, and compute slice overshoot (> max-slice-tokens)
    (cf-assert-true! "esc-bad-pol"
      (cf-rejects-error?
        (lambda ()
          (execute-off-lock-l2-escalation!
            (lambda (th) (th))
            (lambda () (values 0 0 1))
            (lambda (_c _s _l) (values #f #f 0))
            void #f
            (.o max-slice-tokens: 0 max-escalation-tokens: 4 default-max-buffered: 64)))))
    (cf-assert-true! "esc-neg-lim"
      (cf-rejects-error?
        (lambda ()
          (execute-off-lock-l2-escalation!
            (lambda (th) (th))
            (lambda () (values 0 0 -1))
            (lambda (_c _s _l) (values #f #f 0))
            void))))
    (cf-assert-true! "esc-slice-ov"
      (cf-rejects-error?
        (lambda ()
          (execute-off-lock-l2-escalation!
            (lambda (th) (th))
            (lambda () (values 0 0 8))
            (lambda (_c _s slice-lim) (values #t #f (fx+ slice-lim 1)))
            void))))

    ;; 3. Lock-free CAS span drain: delta/tool/final kinds, invalid kind reject, pre-enqueue lock-held trap, exact-once DONE
    (let ((sd (create-lock-free-span-drain 32))
          (done-n 0))
      (cf-assert-false! "sd-open"   (lock-free-span-drain-closed? sd))
      (cf-assert-eq!    "sd-delta"  (lock-free-span-drain-submit! sd 'delta (lambda () 5)) 5)
      ;; Re-entrant enqueue during active drain deterministically exercises post-release `pbox > 0` re-check!
      (let ((re-ran? #f))
        (cf-assert-eq!  "sd-reenq"
          (lock-free-span-drain-submit!
            sd 'delta
            (lambda ()
              (decoupled-sse-enqueue-chunk!
                (lock-free-span-drain-channel sd)
                'tool
                (lambda () (set! re-ran? #t) 4))
              6))
          10)
        (cf-assert-true! "sd-reran" re-ran?))
      (cf-assert-eq!    "sd-tool"   (lock-free-span-drain-submit! sd 'tool  (lambda () 7)) 7)
      (cf-assert-eq!    "sd-final"  (lock-free-span-drain-submit! sd 'final (lambda () 3)) 3)
      (cf-assert-eq!    "sd-bogus"  (lock-free-span-drain-submit! sd 'bogus (lambda () 9)) 0)
      (cf-assert-eq!    "sd-forged" (lock-free-span-drain-submit! sd 'done  (lambda () 9)) 0)
      ;; Lock-held submit MUST trap BEFORE enqueuing and record violation!
      (cf-assert-true!  "sd-lh-sub"
        (cf-rejects-error? (lambda () (lock-free-span-drain-submit! sd 'delta (lambda () 1) #t))))
      ;; Lock-held finish MUST trap BEFORE closing channel!
      (cf-assert-true!  "sd-lh-fin"
        (cf-rejects-error? (lambda () (lock-free-span-drain-finish! sd (lambda () 1) #t))))
      (cf-assert-false! "sd-still-open" (lock-free-span-drain-closed? sd))
      (cf-assert-eq!    "sd-fin1"   (lock-free-span-drain-finish! sd (lambda () (set! done-n (fx+ done-n 1)) 11)) 11)
      (cf-assert-true!  "sd-cl"     (lock-free-span-drain-closed? sd))
      (cf-assert-eq!    "sd-fin2"   (lock-free-span-drain-finish! sd (lambda () (set! done-n (fx+ done-n 1)) 99)) 0)
      (cf-assert-eq!    "sd-post"   (lock-free-span-drain-submit! sd 'delta (lambda () 99)) 0)
      (cf-assert-eq!    "sd-dn1"    done-n 1)
      (let ((st (lock-free-span-drain-stats sd)))
        (cf-assert-true! "sd-runs"  (fx>= (cdr (assq 'drain-runs st)) 4))
        (cf-assert-eq!   "sd-viol"  (cdr (assq 'lock-held-io-violations st)) 2)
        (cf-assert-eq!   "sd-pnd0"  (cdr (assq 'pending st)) 0))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (escalation-stream-objects-sealed?))
    (cf-assert-true! "p8-lbl"    (equal? (resolve-decision-tier-label #f #f 'vulkan) "l1-vulkan-decision-head"))
    (let ((k (if (fx= (fxmodulo (fx+ wid iter) 2) 0) 'delta 'tool)))
      (lock-free-span-drain-submit! %p8-shared-span-drain k (lambda () 1)))
    (let ((st (lock-free-span-drain-stats %p8-shared-span-drain)))
      (cf-assert-eq! "p8-lio0" (cdr (assq 'lock-held-io-violations st)) 0)))

  check-state!:
  (lambda (st tag)
    (let ((ms    (cf-state-int  st "maxSliceTokens"))
          (bad?  (cf-state-bool st "lockIoOrSliceBreachObserved"))
          (seal? (cf-state-bool st "escalationStreamSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":slice") ms 4)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (escalation-stream-objects-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerEscalationStreamObjectsSafetySpec. args))
