;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/streaming-silicon-fabric.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric)

(include "conformance-funflow-runner.ss")

(def %p8-shared-reg
  (make-streaming-silicon-fabric-registry max-sessions: 32))

(.def (RuntimeEmmuStreamingSiliconFabricSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-streaming-silicon-fabric-safety"
  source-path:          "runtime/emmu-kv/streaming-silicon-fabric.ss"
  boundary-probe-id:    "runtime-emmu-streaming-silicon-fabric-safety:bounds"
  concurrency-probe-id: "runtime-emmu-streaming-silicon-fabric-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO facade, capabilities & slot byte estimator
    (cf-assert-true! "sealed"  (streaming-silicon-fabric-sealed?))
    (cf-assert-true! "facade"  (object? StreamingSiliconFabric.))
    (cf-assert-eq!   "caps31"  (streaming-silicon-fabric-caps) 31)
    (cf-assert-true! "has-ssf" (emmu-has-streaming-silicon-fabric?))
    (let ((sb (estimate-dual-substrate-slot-bytes 16 64 512 256 256 4096 4 256)))
      (cf-assert-true! "sb-pos" (> sb 0)))

    ;; 2. Zero-intermediate-list streaming JSON SSE frame encoder
    (let ((sse (encode-streaming-fabric-sse-frame
                 'token-chunk 16
                 (list (cons "ok" #t) (cons "no" #f) (cons "n" 42)
                       (cons "rate" 12.345) (cons "sym" 'emit-accel)
                       (cons "seqs" '(0 1 2)) (cons "tag" "t\"1")))))
      (cf-assert-true! "sse-id"   (and (> (string-length sse) 30)
                                       (string=? (substring sse 0 7) "id: 16\n"))))
    (let ((sse-neg (encode-streaming-fabric-sse-frame "custom" -1 (list (cons "k" 'v)))))
      (cf-assert-true! "sse-noid" (string=? (substring sse-neg 0 14) "event: custom\n")))

    ;; 3. Pure segment start & resume planners (normal, pressure-park, quarantine, reject-tenant, cursor)
    (let ((p-ok (plan-streaming-segment-start 7 total-tokens: 32 chunk-tokens: 16
                  override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0 override-probe-ok?: #t)))
      (cf-assert-eq! "plan-ok-act" (cdr (assq 'segment-action p-ok)) 'emit-accel)
      (cf-assert-eq! "plan-ok-ec"  (cdr (assq 'emit-count p-ok)) 16))
    (let ((p-bad-t (plan-streaming-segment-start 0 override-uma?: #t override-avail-mib: 16384)))
      (cf-assert-eq! "plan-bad-t" (cdr (assq 'segment-action p-bad-t)) 'reject-tenant))
    (let ((p-park (plan-streaming-segment-start 7 total-tokens: 32 chunk-tokens: 16
                    override-uma?: #t override-avail-mib: 512 override-pressure-level: 2 override-probe-ok?: #t)))
      (cf-assert-eq! "plan-park" (cdr (assq 'segment-action p-park)) 'park-pressure))
    (let ((p-res-rep (plan-streaming-segment-resume 7 7 #t 1000 60000 2000 16 8 32 16
                       override-uma?: #t override-avail-mib: 16384)))
      (cf-assert-eq! "res-replay" (cdr (assq 'segment-action p-res-rep)) 'reject-cursor)
      (cf-assert-eq! "res-cstat"  (cdr (assq 'cursor-status p-res-rep)) 'replay))
    (let ((p-res-ahd (plan-streaming-segment-resume 7 7 #t 1000 60000 2000 16 24 32 16
                       override-uma?: #t override-avail-mib: 16384)))
      (cf-assert-eq! "res-ahead"  (cdr (assq 'cursor-status p-res-ahd)) 'ahead))

    ;; 4. Live wave start -> pressure park -> cap full -> resume -> complete -> reap & O(1) parked count!
    (let ((bank (make-dual-silicon-bank max-slots: 4))
          (reg  (make-streaming-silicon-fabric-registry max-sessions: 2)))
      ;; Tenant 0 rejected fail-closed (403)
      (let-values (((ok1 c1 _ct1 _p1 _m1)
                    (start-streaming-silicon-wave! bank reg 0 override-uma?: #t override-avail-mib: 16384 now-ms: 1000)))
        (cf-assert-false! "t0-rej" ok1)
        (cf-assert-eq!    "t0-403" c1 403))
      ;; Start wave 1 under pressure -> parked (O(1) parked-count = 1)
      (let-values (((ok2 c2 _ct2 _p2 m2)
                    (start-streaming-silicon-wave! bank reg 7 total-tokens: 32 chunk-tokens: 16
                      override-uma?: #t override-avail-mib: 512 override-pressure-level: 2 now-ms: 1000)))
        (cf-assert-true! "p1-ok"  ok2)
        (cf-assert-eq!   "p1-200" c2 200)
        (let ((sid1 (cdr (assq 'checkpoint-id m2))))
          ;; Start wave 2 under normal UMA -> emits 16/32 and parks (parked-count = 2)
          (let-values (((ok3 c3 _ct3 _p3 m3)
                        (start-streaming-silicon-wave! bank reg 7 total-tokens: 32 chunk-tokens: 16
                          override-uma?: #t override-avail-mib: 16384 now-ms: 1000)))
            (cf-assert-true! "w2-ok"  ok3)
            (cf-assert-eq!   "w2-200" c3 200)
            (let ((sid2 (cdr (assq 'checkpoint-id m3))))
              ;; Registry full (max-sessions=2, parked=2) -> 503 fail-closed!
              (let-values (((ok4 c4 _ct4 _p4 _m4)
                            (start-streaming-silicon-wave! bank reg 7 total-tokens: 32 chunk-tokens: 16
                              override-uma?: #t override-avail-mib: 512 override-pressure-level: 2 now-ms: 1000)))
                (cf-assert-false! "cap-rej" ok4)
                (cf-assert-eq!    "cap-503" c4 503))
              ;; Cross-tenant resume rejected (403)
              (let-values (((okr1 cr1 _ctr1 _pr1 _mr1)
                            (resume-streaming-silicon-wave! bank reg sid2 99 16 override-uma?: #t override-avail-mib: 16384 now-ms: 1100)))
                (cf-assert-false! "xt-rej" okr1)
                (cf-assert-eq!    "xt-403" cr1 403))
              ;; Replay cursor rejected (409)
              (let-values (((okr2 cr2 _ctr2 _pr2 _mr2)
                            (resume-streaming-silicon-wave! bank reg sid2 7 0 override-uma?: #t override-avail-mib: 16384 now-ms: 1100)))
                (cf-assert-false! "rep-rej" okr2)
                (cf-assert-eq!    "rep-409" cr2 409))
              ;; Valid resume completes wave 2 (32/32) -> parked-count drops 2 -> 1
              (let-values (((okr3 cr3 _ctr3 _pr3 mr3)
                            (resume-streaming-silicon-wave! bank reg sid2 7 16 override-uma?: #t override-avail-mib: 16384 now-ms: 1200)))
                (cf-assert-true! "res-ok"   okr3)
                (cf-assert-eq!   "res-200"  cr3 200)
                (cf-assert-true! "res-done" (cdr (assq 'complete? mr3))))
              ;; Reap expired wave 1 -> parked-count drops 1 -> 0
              (let ((reaped (reap-streaming-silicon-sessions! reg now-ms: (+ 1000 +rsb-max-ttl-ms+ 5000))))
                (cf-assert-eq! "reaped-1" reaped 1))
              ;; Verify freed capacity actually admits 2 fresh parked waves (proves O(1) parked-count decremented)
              (let-values (((ok5 c5 _ct5 _p5 _m5)
                            (start-streaming-silicon-wave! bank reg 7 total-tokens: 32 chunk-tokens: 16
                              override-uma?: #t override-avail-mib: 512 override-pressure-level: 2 now-ms: (+ 1000 +rsb-max-ttl-ms+ 6000))))
                (cf-assert-true! "post-reap-park-1" ok5)
                (cf-assert-eq!   "post-reap-200-1"  c5 200)
                (let-values (((ok6 c6 _ct6 _p6 _m6)
                              (start-streaming-silicon-wave! bank reg 7 total-tokens: 32 chunk-tokens: 16
                                override-uma?: #t override-avail-mib: 512 override-pressure-level: 2 now-ms: (+ 1000 +rsb-max-ttl-ms+ 6000))))
                  (cf-assert-true! "post-reap-park-2" ok6)
                  (cf-assert-eq!   "post-reap-200-2"  c6 200)))
              (let ((tel (streaming-silicon-fabric-telemetry reg)))
                (cf-assert-eq! "tel-park" (cdr (assq 'parked-sessions tel)) 2)
                (cf-assert-eq! "tel-comp" (cdr (assq 'completed-sessions tel)) 1)
                (cf-assert-eq! "tel-exp"  (cdr (assq 'expired-sessions tel)) 1)
                (cf-assert-eq! "tel-emit" (cdr (assq 'emitted-tokens-total tel)) 32)
                (cf-assert-true! "tel-trej" (>= (cdr (assq 'tenant-rejected-total tel)) 2)))))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (streaming-silicon-fabric-sealed?))
    (let ((p (plan-streaming-segment-start (fx+ 1 (fxmodulo (fx+ wid iter) 8))
               total-tokens: 32 chunk-tokens: 16 override-uma?: #t override-avail-mib: 16384)))
      (cf-assert-eq! "p8-act" (cdr (assq 'segment-action p)) 'emit-accel))
    (let ((tel (streaming-silicon-fabric-telemetry %p8-shared-reg)))
      (cf-assert-eq! "p8-caps" (cdr (assq 'hardware-ssf-caps tel)) 31)))

  check-state!:
  (lambda (st tag)
    (let ((cap   (cf-state-int  st "maxSessionsCap"))
          (pc    (cf-state-int  st "parkedCount"))
          (bad?  (cf-state-bool st "parkOverflowOrCursorDriftObserved"))
          (seal? (cf-state-bool st "fabricSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cap") cap 64)
      (cf-assert-true!  (string-append tag ":pc-bounds") (and (fx>= pc 0) (fx<= pc cap)))
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (streaming-silicon-fabric-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuStreamingSiliconFabricSafetySpec. args))
