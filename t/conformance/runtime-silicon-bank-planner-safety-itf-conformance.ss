;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/silicon-bank-planner.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/silicon-bank-planner)

(include "conformance-funflow-runner.ss")

(.def (RuntimeSiliconBankPlannerSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-silicon-bank-planner-safety"
  source-path:          "runtime/emmu-kv/silicon-bank-planner.ss"
  boundary-probe-id:    "runtime-silicon-bank-planner-safety:bounds"
  concurrency-probe-id: "runtime-silicon-bank-planner-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed action/status bounds
    (cf-assert-true!  "planner-sealed" (silicon-bank-planner-sealed?))
    (cf-assert-true!  "res-0"          (rsb-residency-action-valid? 0))
    (cf-assert-true!  "res-4"          (rsb-residency-action-valid? 4))
    (cf-assert-false! "res-neg"        (rsb-residency-action-valid? -1))
    (cf-assert-false! "res-5"          (rsb-residency-action-valid? 5))
    (cf-assert-false! "res-sym"        (rsb-residency-action-valid? 'ok))
    (cf-assert-true!  "seg-0"          (ssf-segment-action-valid? 0))
    (cf-assert-true!  "seg-8"          (ssf-segment-action-valid? 8))
    (cf-assert-false! "seg-neg"        (ssf-segment-action-valid? -1))
    (cf-assert-false! "seg-9"          (ssf-segment-action-valid? 9))
    (cf-assert-true!  "cur-0"          (ssf-cursor-status-valid? 0))
    (cf-assert-true!  "cur-4"          (ssf-cursor-status-valid? 4))
    (cf-assert-false! "cur-neg"        (ssf-cursor-status-valid? -1))
    (cf-assert-false! "cur-5"          (ssf-cursor-status-valid? 5))

    ;; 2. QoS tier selection (incl. gpu<=0 fail-closed)
    (cf-assert-eq! "qos-g0"   (rsb-select-tdp-qos-tier-pure 100 0 #t) 1)
    (cf-assert-eq! "qos-gneg" (rsb-select-tdp-qos-tier-pure 100 -5 #t) 1)
    (cf-assert-eq! "qos-t0"   (rsb-select-tdp-qos-tier-pure 100 200 #t) 0)
    (cf-assert-eq! "qos-t1a"  (rsb-select-tdp-qos-tier-pure 100 200 #f) 1)
    (cf-assert-eq! "qos-t1b"  (rsb-select-tdp-qos-tier-pure 300 200 #t) 1)
    (cf-assert-eq! "qos-t2"   (rsb-select-tdp-qos-tier-pure 301 200 #t) 2)

    ;; 3. Residency action planner (all 5 outcomes)
    (cf-assert-eq! "res-audit-cold" (rsb-plan-residency-action-pure #t #f 0 8192 2048 4096 #t #f 8 4 2 2) 3)
    (cf-assert-eq! "res-quar-hot"   (rsb-plan-residency-action-pure #f #t 2 512  2048 4096 #f #f 8 4 2 2) 0)
    (cf-assert-eq! "res-susp-p2"    (rsb-plan-residency-action-pure #f #f 2 8192 2048 4096 #f #f 8 4 2 2) 4)
    (cf-assert-eq! "res-susp-floor" (rsb-plan-residency-action-pure #f #f 0 2047 1024 4096 #f #f 8 4 2 2) 4)
    (cf-assert-eq! "res-tiered"     (rsb-plan-residency-action-pure #f #f 0 8192 2048 4096 #t #f 8 4 2 2) 2)
    (cf-assert-eq! "res-migrate"    (rsb-plan-residency-action-pure #f #f 1 8192 2048 4096 #f #f 8 4 2 2) 1)
    (cf-assert-eq! "res-steady"     (rsb-plan-residency-action-pure #f #f 0 8192 2048 4096 #f #f 8 4 2 2) 0)

    ;; 4. Pressure eviction raw
    (let-values (((ev fd pr) (rsb-plan-pressure-eviction-raw 2 8192 2048 4096 5)))
      (cf-assert-eq! "ev2-n" ev 5) (cf-assert-true! "ev2-fd" fd) (cf-assert-eq! "ev2-pr" pr 2))
    (let-values (((ev fd pr) (rsb-plan-pressure-eviction-raw 1 8192 2048 4096 5)))
      (cf-assert-eq! "ev1-n" ev 3) (cf-assert-false! "ev1-fd" fd) (cf-assert-eq! "ev1-pr" pr 1))
    (let-values (((ev fd pr) (rsb-plan-pressure-eviction-raw 1 8192 2048 4096 0)))
      (cf-assert-eq! "ev1z-n" ev 0) (cf-assert-false! "ev1z-fd" fd) (cf-assert-eq! "ev1z-pr" pr 1))
    (let-values (((ev fd pr) (rsb-plan-pressure-eviction-raw 0 8192 2048 4096 5)))
      (cf-assert-eq! "ev0-n" ev 0) (cf-assert-false! "ev0-fd" fd) (cf-assert-eq! "ev0-pr" pr 0))

    ;; 5. Wave lifecycle planner
    (let-values (((wa ra ea pin ev adm qos)
                  (rsb-plan-wave-lifecycle-pure 0 #f #f 0 8192 2048 4096 #f #f 8 4 2 2 4 0 8 100 500 #t)))
      (cf-assert-eq! "wl-bad-ten" wa 3) (cf-assert-eq! "wl-bad-ra" ra 4) (cf-assert-false! "wl-bad-adm" adm))
    (let-values (((wa ra ea pin ev adm qos)
                  (rsb-plan-wave-lifecycle-pure 1 #f #f 2 1024 2048 4096 #f #f 8 4 2 2 4 1 8 100 500 #t)))
      (cf-assert-eq! "wl-park" wa 2) (cf-assert-eq! "wl-park-pin" pin 0))
    (let-values (((wa ra ea pin ev adm qos)
                  (rsb-plan-wave-lifecycle-pure 1 #f #f 2 1024 2048 4096 #f #f 8 4 2 2 4 256 1000 100 500 #t)))
      (cf-assert-eq! "wl-cap" wa 4))
    (let-values (((wa ra ea pin ev adm qos)
                  (rsb-plan-wave-lifecycle-pure 1 #t #f 0 8192 2048 4096 #f #f 8 4 2 2 4 0 8 100 500 #t)))
      (cf-assert-eq! "wl-quar" wa 1) (cf-assert-true! "wl-quar-ea" ea) (cf-assert-false! "wl-quar-adm" adm))
    (let-values (((wa ra ea pin ev adm qos)
                  (rsb-plan-wave-lifecycle-pure 1 #f #f 0 8192 2048 4096 #f #f 8 4 2 2 4 0 8 100 500 #t)))
      (cf-assert-eq! "wl-acc" wa 0) (cf-assert-true! "wl-acc-adm" adm) (cf-assert-eq! "wl-acc-qos" qos 0))

    ;; 6. Resume decision planner (incl. negative TTL & clock skew)
    (let-values (((rd _ra _ea _ff _ae _p _ev)
                  (rsb-plan-resume-decision-pure 1 2 #t 100 200 1000 #f #f 0 8192 2048 4096 #f #f 8 4 2 2 2)))
      (cf-assert-eq! "res-bad-ten" rd 3))
    (let-values (((rd _ra _ea _ff _ae _p _ev)
                  (rsb-plan-resume-decision-pure 1 1 #f 100 200 1000 #f #f 0 8192 2048 4096 #f #f 8 4 2 2 2)))
      (cf-assert-eq! "res-not-parked" rd 4))
    (let-values (((rd _ra _ea _ff _ae _p _ev)
                  (rsb-plan-resume-decision-pure 1 1 #t 100 100 -1 #f #f 0 8192 2048 4096 #f #f 8 4 2 2 2)))
      (cf-assert-eq! "res-neg-ttl" rd 5))
    (let-values (((rd _ra _ea _ff _ae _p _ev)
                  (rsb-plan-resume-decision-pure 1 1 #t 200 100 1000 #f #f 0 8192 2048 4096 #f #f 8 4 2 2 2)))
      (cf-assert-eq! "res-skew" rd 5))
    (let-values (((rd _ra _ea _ff _ae _p _ev)
                  (rsb-plan-resume-decision-pure 1 1 #t 100 200 1000 #f #f 2 1024 2048 4096 #f #f 8 4 2 2 2)))
      (cf-assert-eq! "res-stay" rd 2))
    (let-values (((rd _ra ea ff ae _p _ev)
                  (rsb-plan-resume-decision-pure 1 1 #t 100 200 1000 #t #f 0 8192 2048 4096 #t #f 8 4 2 2 2)))
      (cf-assert-eq! "res-quar" rd 1) (cf-assert-true! "res-quar-ff" ff) (cf-assert-false! "res-quar-ae" ae))
    (let-values (((rd _ra ea ff ae _p _ev)
                  (rsb-plan-resume-decision-pure 1 1 #t 100 200 1000 #f #f 0 8192 2048 4096 #f #f 8 4 2 2 2)))
      (cf-assert-eq! "res-acc" rd 0) (cf-assert-true! "res-acc-ae" ae))

    ;; 7. Byte estimation, budget, and fail-closed byte eviction
    (cf-assert-true! "est-pos"  (> (ssf-estimate-dual-slot-bytes-pure 2 4 512 256 128 1024 2 4) 0))
    (cf-assert-eq!   "est-neg"  (ssf-estimate-dual-slot-bytes-pure 2 4 -10 256 128 1024 2 0) 0)
    (cf-assert-eq!   "bud-fb"   (ssf-effective-byte-budget-pure 1000 5000 5000 100 #f 400) 400)
    (cf-assert-eq!   "bud-low"  (ssf-effective-byte-budget-pure 1000 100  5000 100 #t 400) 0)
    (cf-assert-eq!   "bud-nbps" (ssf-effective-byte-budget-pure 1000 9000 -500 100 #t 400) 0)
    (cf-assert-eq!   "bud-cap"  (ssf-effective-byte-budget-pure 1000 20000 9000 10000 #t 400) 1000)
    (let-values (((eff ev ok? pr?) (ssf-plan-byte-eviction-pure -1 10 5 100)))
      (cf-assert-false! "be-neg-act" ok?) (cf-assert-true! "be-neg-pr" pr?))
    (let-values (((eff ev ok? pr?) (ssf-plan-byte-eviction-pure 10 10 -1 100)))
      (cf-assert-false! "be-neg-inc" ok?))
    (let-values (((eff ev ok? pr?) (ssf-plan-byte-eviction-pure 80 10 30 100)))
      (cf-assert-false! "be-over" ok?) (cf-assert-eq! "be-over-ev" ev 10))
    (let-values (((eff ev ok? pr?) (ssf-plan-byte-eviction-pure 20 10 30 100)))
      (cf-assert-true! "be-clean-ok" ok?) (cf-assert-eq! "be-clean-ev" ev 0) (cf-assert-false! "be-clean-pr" pr?))
    (let-values (((eff ev ok? pr?) (ssf-plan-byte-eviction-pure 20 70 30 100)))
      (cf-assert-true! "be-ev-ok" ok?) (cf-assert-eq! "be-ev-n" ev 20) (cf-assert-true! "be-ev-pr" pr?))

    ;; 8. Cursor validator (incl. fail-closed negative checks)
    (let-values (((st s e c) (ssf-validate-cursor-pure -1 0 10 4)))
      (cf-assert-eq! "cur-neg-com" st 4) (cf-assert-eq! "cur-neg-c" c 0))
    (let-values (((st s e c) (ssf-validate-cursor-pure 0 -1 10 4)))
      (cf-assert-eq! "cur-neg-res" st 4))
    (let-values (((st s e c) (ssf-validate-cursor-pure 0 0 -5 4)))
      (cf-assert-eq! "cur-neg-tot" st 4))
    (let-values (((st s e c) (ssf-validate-cursor-pure 0 0 10 -1)))
      (cf-assert-eq! "cur-neg-chk" st 4))
    (let-values (((st s e c) (ssf-validate-cursor-pure 4 2 10 4)))
      (cf-assert-eq! "cur-replay" st 2))
    (let-values (((st s e c) (ssf-validate-cursor-pure 4 6 10 4)))
      (cf-assert-eq! "cur-ahead" st 3))
    (let-values (((st s e c) (ssf-validate-cursor-pure 10 10 10 4)))
      (cf-assert-eq! "cur-done" st 1))
    (let-values (((st s e c) (ssf-validate-cursor-pure 8 8 10 4)))
      (cf-assert-eq! "cur-ok" st 0) (cf-assert-eq! "cur-s" s 8) (cf-assert-eq! "cur-e" e 10) (cf-assert-eq! "cur-c" c 2))

    ;; 9. Stream start & resume planners (incl. capped parked-wave capacity bugfix)
    (let-values (((sa cs _ra _ea _ff _ae _p _es _ee _ec _ns _ev _bo _av _pr _po _be _ne)
                  (ssf-plan-stream-start-pure 0 #f #f 8192 2048 4096 0 #t #f #f 8 4 2 2 2 0 8 16 4 10 10 10 1000 5000 0 500)))
      (cf-assert-eq! "ss-bad-ten" sa 4))
    (let-values (((sa cs _ra _ea _ff _ae _p _es _ee _ec _ns _ev _bo _av _pr _po _be _ne)
                  (ssf-plan-stream-start-pure 1 #f #f 8192 2048 4096 0 #t #f #f 8 4 2 2 2 0 8 -4 4 10 10 10 1000 5000 0 500)))
      (cf-assert-eq! "ss-bad-cur" sa 5))
    ;; Byte pressure with parked-count=256 and max-parked=1000 MUST clamp to 256 -> reject-capacity (8)!
    (let-values (((sa cs _ra _ea _ff _ae _p _es _ee _ec _ns _ev _bo _av _pr _po _be _ne)
                  (ssf-plan-stream-start-pure 1 #f #f 8192 2048 4096 0 #t #f #f 8 4 2 2 2 256 1000 16 4 900 10 200 1000 5000 0 500)))
      (cf-assert-eq! "ss-overcap" sa 8))
    (let-values (((sa cs _ra _ea _ff _ae _p _es _ee _ec _ns _ev _bo _av _pr _po _be _ne)
                  (ssf-plan-stream-start-pure 1 #f #f 8192 2048 4096 0 #t #f #f 8 4 2 2 2 1 8 16 4 900 10 200 1000 5000 0 500)))
      (cf-assert-eq! "ss-park" sa 2))
    (let-values (((sa cs _ra _ea _ff _ae _p _es _ee ec _ns _ev _bo _av _pr _po _be _ne)
                  (ssf-plan-stream-start-pure 1 #f #f 8192 2048 4096 0 #t #f #f 8 4 2 2 2 0 8 16 4 10 10 10 1000000 5000 0 500)))
      (cf-assert-eq! "ss-accel" sa 0) (cf-assert-eq! "ss-ec" ec 4))

    (let-values (((sa cs _ra _ea _ff _ae _p _es _ee _ec _ns _ev _bo _av _pr _po _be _ne)
                  (ssf-plan-stream-resume-pure 1 1 #t 100 1000 200 16 16 16 4 #f #f 8192 2048 4096 0 #t #f #f 8 4 2 2 2 10 10 10 1000000 5000 0 500)))
      (cf-assert-eq! "sr-done" sa 3))
    (let-values (((sa cs _ra _ea _ff _ae _p _es _ee _ec _ns _ev _bo _av _pr _po _be _ne)
                  (ssf-plan-stream-resume-pure 1 1 #t 100 1000 200 4 2 16 4 #f #f 8192 2048 4096 0 #t #f #f 8 4 2 2 2 10 10 10 1000000 5000 0 500)))
      (cf-assert-eq! "sr-replay" sa 5))
    (let-values (((sa cs _ra _ea _ff _ae _p _es _ee ec _ns _ev _bo _av _pr _po _be _ne)
                  (ssf-plan-stream-resume-pure 1 1 #t 100 1000 200 4 4 16 4 #f #f 8192 2048 4096 0 #t #f #f 8 4 2 2 2 10 10 10 1000000 5000 0 500)))
      (cf-assert-eq! "sr-accel" sa 0) (cf-assert-eq! "sr-ec" ec 4)))

  concurrency-check!:
  (lambda ()
    (let ((threads
           (let lp ((i 0) (acc '()))
             (if (fx>= i 8)
               acc
               (lp (fx+ i 1)
                   (cons (spawn
                           (lambda ()
                             (let k ((j 0))
                               (when (fx< j 25)
                                 (cf-assert-true! "c-sealed" (silicon-bank-planner-sealed?))
                                 (let-values (((st _s _e c) (ssf-validate-cursor-pure 0 0 16 4)))
                                   (cf-assert-eq! "c-st" st 0)
                                   (cf-assert-eq! "c-ec" c 4))
                                 (k (fx+ j 1))))))
                         acc))))))
      (for-each thread-join! threads)))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "segmentActionCount"))
          (bad? (cf-state-bool st "negCursorOrOvercapAdmitted"))
          (sld? (cf-state-bool st "plannerSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 9)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeSiliconBankPlannerSafetySpec. args))
