;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Multi-Core N:M Test Suite for Zero-Pinned-Carrier SRFI-226
;;; One-Shot Delimited-Continuation Async Staging Scheduler
;;; (`t/yanxu/Server/staging-nm-async-scheduler-test.ss`).
;;;
;;; Verifies:
;;;   1. 64 logical SRFI-226 async fibers multiplexed on 1 carrier (`0` pinned carriers,
;;;      compute-wave overlap, strict linear single-shot resumption, `<= 32` quantum cap).
;;;   2. 120Hz VSync guard budget clamping (`0` closed, `<= 8` tight `< 5333 us`, `<= 32` open).
;;;   3. Multi-hop non-blocking UC silent drop -> idempotent IP escape + 10-QP deflection.
;;;   4. Atomic Tree-Race cancellation + immediate arena slot release + stale-epoch fence +
;;;      48-bit packed epoch-checked slot reuse (`0` leaked slots, `0` zombie resumes).
;;;   5. Law-3 fail-closed pre-gate, oversize pre-gate, commit-barrier safety & sync fallback.
;;;   6. True Multi-Core N:M SMP storm (8 carriers x 256 async fibers, `0` leaks, `0` double-resumes).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
        :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/nm-async-scheduler)

(export staging-nm-async-scheduler-test)

(def (alist-ref/0 al key)
  (let ((p (assq key al))) (if p (cdr p) 0)))

(def (make-tagged-u8 len tag)
  (let ((v (make-u8vector len 0)))
    (let lp ((i 0))
      (when (fx< i len)
        (u8vector-set! v i (fxand (fx+ tag i) #xFF))
        (lp (fx+ i 1))))
    v))

(def staging-nm-async-scheduler-test
  (test-suite "Zero-Pinned-Carrier SRFI-226 One-Shot N:M Async Staging Scheduler"

    (test-case "1. 64 logical SRFI-226 fibers multiplexed on 1 carrier with 0 pinned carriers and exact linear resume"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((ep     (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
             (sched  (create-staging-nm-async-scheduler ep))
             (n      64)
             (done-v (make-vector n 0))
             (rcpt-v (make-vector n #f))
             (pay    (make-tagged-u8 512 #x11)))
        (try
          (check (staging-nm-scheduler-overlap-admissible? 80 140) => #t)
          (check (staging-nm-scheduler-overlap-admissible? 0 140) => #f)
          ;; Park all 64 logical actors on a single carrier without blocking.
          (let lp ((i 0))
            (when (fx< i n)
              (let ((res (staging-nm-scheduler-run-actor!
                           sched
                           (lambda ()
                             (check (staging-nm-scheduler-active? sched) => #t)
                             (let ((r (staging-nm-async-send-capsule!
                                        sched +staging-kind-pd-capsule+ (fxmodulo i 10) 1
                                        (fx+ 1000 i) 20 pay 512 0 0)))
                               (vector-set! done-v i (fx+ (vector-ref done-v i) 1))
                               (vector-set! rcpt-v i r)
                               r)))))
                (check res => 'suspended))
              (lp (fx+ i 1))))
          ;; All 64 fibers parked with strictly 0 pinned carriers!
          (let ((st0 (staging-nm-scheduler-stats sched)))
            (check (alist-ref/0 st0 'parked-fibers) => n)
            (check (alist-ref/0 st0 'carrier-procs) => (fxmax 1 (host-os-port-processor-count)))
            (check (alist-ref/0 st0 'pinned-carriers) => 0)
            (check (alist-ref/0 st0 'suspended-total) => n)
            (check (alist-ref/0 st0 'resumed-total) => 0)
            (check (alist-ref/0 st0 'inflight-tickets) => n)
            (check (alist-ref/0 st0 'inflight-arena-slots) => n))
          ;; Harvest in strict VSync <= 32 micro-quanta: 32 + 32 = 64.
          (let ((h1 (staging-nm-scheduler-harvest-quantum! sched #f 32)))
            (check h1 => 32)
            (check (alist-ref/0 (staging-nm-scheduler-stats sched) 'parked-fibers) => 32))
          (let ((h2 (staging-nm-scheduler-harvest-quantum! sched #f 32)))
            (check h2 => 32))
          (let ((st1 (staging-nm-scheduler-stats sched)))
            (check (alist-ref/0 st1 'parked-fibers) => 0)
            (check (alist-ref/0 st1 'pinned-carriers) => 0)
            (check (alist-ref/0 st1 'resumed-total) => n)
            (check (alist-ref/0 st1 'harvest-quanta) => 2)
            (check (alist-ref/0 st1 'inflight-tickets) => 0)
            (check (alist-ref/0 st1 'inflight-arena-slots) => 0))
          ;; Verify exact-once linear resumption and intact receipts.
          (let chk ((i 0))
            (when (fx< i n)
              (check (vector-ref done-v i) => 1)
              (let ((r (vector-ref rcpt-v i)))
                (check (staging-tx-receipt-status r) => 'ok-fast)
                (check (staging-tx-receipt-route r) => 'fast-ring)
                (check (staging-tx-receipt-epoch-seq r) => (fx+ 1000 i)))
              (chk (fx+ i 1))))
          (finally
            (close-staging-transport-endpoint! ep)))))

    (test-case "2. 120Hz VSync guard clamps async harvest quantum (0 closed, <=8 tight, <=32 open)"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((ep     (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
             (sched  (create-staging-nm-async-scheduler ep))
             (n      24)
             (done-af (make-atomic-fxbox 0))
             (pay    (make-tagged-u8 256 #x22))
             (g-closed (vsync-pre-wave-guard-create))
             (g-tight  (vsync-pre-wave-guard-create))
             (g-open   (vsync-pre-wave-guard-create)))
        (vsync-pre-wave-close! g-closed)
        (atomic-fxbox-set! (vsync-pre-wave-guard-ui-headroom-b g-tight) 3000 (memory-order release))
        (atomic-fxbox-set! (vsync-pre-wave-guard-ui-headroom-b g-open) 7200 (memory-order release))
        (try
          (let lp ((i 0))
            (when (fx< i n)
              (staging-nm-scheduler-run-actor!
                sched
                (lambda ()
                  (staging-nm-async-send-capsule!
                    sched +staging-kind-probe-256b+ (fxmodulo i 10) 1 (fx+ 2000 i) 15 pay 256 0 0)
                  (atomic-fxbox-fetch-add! done-af 1 (memory-order release))))
              (lp (fx+ i 1))))
          ;; Closed VSync guard: 0 CQEs harvested!
          (check (staging-nm-scheduler-harvest-quantum! sched g-closed 32) => 0)
          (check (atomic-fxbox-ref done-af (memory-order acquire)) => 0)
          (check (alist-ref/0 (staging-nm-scheduler-stats sched) 'parked-fibers) => 24)
          ;; Tight VSync headroom (< 5333 us): strictly clamped to 8!
          (check (staging-nm-scheduler-harvest-quantum! sched g-tight 32) => 8)
          (check (atomic-fxbox-ref done-af (memory-order acquire)) => 8)
          (check (alist-ref/0 (staging-nm-scheduler-stats sched) 'parked-fibers) => 16)
          ;; Open VSync guard: drains remaining 16 cleanly.
          (check (staging-nm-scheduler-drain-until-idle! sched g-open 32) => 16)
          (check (atomic-fxbox-ref done-af (memory-order acquire)) => 24)
          (let ((st (staging-nm-scheduler-stats sched)))
            (check (alist-ref/0 st 'parked-fibers) => 0)
            (check (alist-ref/0 st 'inflight-tickets) => 0)
            (check (alist-ref/0 st 'inflight-arena-slots) => 0))
          (finally
            (close-staging-transport-endpoint! ep)))))

    (test-case "3. Multi-hop non-blocking UC silent drop -> idempotent IP escape + 10-QP deflection"
      (let ((uc-drop-cap
              (make-native-blind-interconnect-port-capability
                'nm-async-uc-drop
                fault-hook:
                (lambda (_peer _off _flen tkt)
                  (if (fx= (fxand tkt 1) 1)
                    +interconnect-status-uc-dropped+
                    +interconnect-status-ok+)))))
        (register-blind-interconnect-port-capability! uc-drop-cap)
        (try
          (let* ((ep     (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
                 (sched  (create-staging-nm-async-scheduler ep))
                 (n      32)
                 (done-v (make-vector n 0))
                 (rcpt-v (make-vector n #f))
                 (pay    (make-tagged-u8 1024 #x33)))
            (try
              (let lp ((i 0))
                (when (fx< i n)
                  (let ((peer (fxmodulo i 16))
                        (eseq (fx+ 3000 i)))
                    (check
                      (staging-nm-scheduler-run-actor!
                        sched
                        (lambda ()
                          (let ((r (staging-nm-async-send-capsule!
                                     sched +staging-kind-pd-capsule+ peer 1 eseq 30 pay 1024 0 0)))
                            (vector-set! done-v i (fx+ (vector-ref done-v i) 1))
                            (vector-set! rcpt-v i r)
                            r)))
                      => 'suspended))
                  (lp (fx+ i 1))))
              ;; All 32 fibers parked non-blockingly across fast-ring + IP-deflect ring!
              (check (alist-ref/0 (staging-nm-scheduler-stats sched) 'parked-fibers) => 32)
              (check (alist-ref/0 (staging-nm-scheduler-stats sched) 'pinned-carriers) => 0)
              (staging-nm-scheduler-drain-until-idle! sched #f 64)
              (let ((fast-ok 0) (uc-esc 0) (qp-def 0))
                (let chk ((i 0))
                  (when (fx< i n)
                    (check (vector-ref done-v i) => 1)
                    (let* ((r  (vector-ref rcpt-v i))
                           (st (staging-tx-receipt-status r))
                           (rt (staging-tx-receipt-route r)))
                      (check (staging-tx-receipt-epoch-seq r) => (fx+ 3000 i))
                      (cond
                        ((and (eq? st 'ok-fast) (eq? rt 'fast-ring))
                         (set! fast-ok (fx+ fast-ok 1)))
                        ((and (eq? st 'ok-ip-escaped) (eq? rt 'ip-escape))
                         (set! uc-esc (fx+ uc-esc 1)))
                        ((and (eq? st 'ok-ip-deflected) (eq? rt 'ip-escape))
                         (set! qp-def (fx+ qp-def 1)))
                        (else (error "unexpected async receipt" st rt))))
                    (chk (fx+ i 1))))
                (check (fx+ fast-ok uc-esc qp-def) => n)
                (check (fx> fast-ok 0) => #t)
                (check (fx> uc-esc 0) => #t)
                (check (fx= qp-def 12) => #t))
              (let ((st (staging-nm-scheduler-stats sched)))
                (check (fx> (alist-ref/0 st 'ip-async-hops) 12) => #t)
                (check (alist-ref/0 st 'parked-fibers) => 0)
                (check (alist-ref/0 st 'inflight-tickets) => 0)
                (check (alist-ref/0 st 'inflight-arena-slots) => 0))
              (finally
                (close-staging-transport-endpoint! ep))))
          (finally
            (dock-blind-interconnect-port-capability! #t)))))

    (test-case "4. Atomic Tree-Race cancel releases arena slots immediately, fences late CQEs, and reuses slots ABA-free"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((ep        (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
             (sched     (create-staging-nm-async-scheduler ep))
             (n         16)
             (tkts      (make-vector n -1))
             (resumed-v (make-vector n 0))
             (new-ok-af (make-atomic-fxbox 0))
             (pay       (make-tagged-u8 512 #x44)))
        (try
          ;; Park 16 actors capturing each armed ticket.
          (let lp ((i 0))
            (when (fx< i n)
              (staging-nm-scheduler-run-actor!
                sched
                (lambda ()
                  (staging-nm-async-send-capsule!
                    sched +staging-kind-probe-256b+ (fxmodulo i 10) 1 (fx+ 4000 i) 10 pay 512 0 0
                    (lambda (tkt) (vector-set! tkts i tkt)))
                  (vector-set! resumed-v i (fx+ (vector-ref resumed-v i) 1))))
              (lp (fx+ i 1))))
          ;; Cancel all 8 even tickets mid-flight before any harvest!
          (let c ((i 0))
            (when (fx< i n)
              (when (fx= (fxand i 1) 0)
                (let ((tkt (vector-ref tkts i)))
                  (check (staging-nm-scheduler-cancel-ticket! sched tkt) => #t)
                  ;; Duplicate cancel on same epoch returns #f (strictly-once).
                  (check (staging-nm-scheduler-cancel-ticket! sched tkt) => #f)))
              (c (fx+ i 1))))
          ;; Immediately verify 0 leaked arena slots for the 8 cancelled tickets!
          (let ((st-mid (staging-nm-scheduler-stats sched)))
            (check (alist-ref/0 st-mid 'cancelled-total) => 8)
            (check (alist-ref/0 st-mid 'parked-fibers) => 8)
            (check (alist-ref/0 st-mid 'inflight-tickets) => 8)
            (check (alist-ref/0 st-mid 'inflight-arena-slots) => 8))
          ;; Immediately launch 8 replacement actors reusing freed slots (tests 48-bit epoch non-aliasing).
          (let r ((j 0))
            (when (fx< j 8)
              (staging-nm-scheduler-run-actor!
                sched
                (lambda ()
                  (let ((rcpt (staging-nm-async-send-capsule!
                                sched +staging-kind-probe-256b+ j 1 (fx+ 5000 j) 10 pay 512 0 0)))
                    (when (eq? (staging-tx-receipt-status rcpt) 'ok-fast)
                      (atomic-fxbox-fetch-add! new-ok-af 1 (memory-order release))))))
              (r (fx+ j 1))))
          ;; Drain everything: late CQEs for cancelled tickets must be 'stale-epoch-fenced!
          (staging-nm-scheduler-drain-until-idle! sched #f 64)
          (let chk ((i 0))
            (when (fx< i n)
              (if (fx= (fxand i 1) 0)
                (check (vector-ref resumed-v i) => 0)
                (check (vector-ref resumed-v i) => 1))
              (chk (fx+ i 1))))
          (check (atomic-fxbox-ref new-ok-af (memory-order acquire)) => 8)
          (let ((bst (oneshot-ticket-bank-stats (staging-transport-endpoint-ticket-bank ep)))
                (st  (staging-nm-scheduler-stats sched)))
            (check (fx>= (alist-ref/0 bst 'stale-reject-total) 8) => #t)
            (check (alist-ref/0 st 'parked-fibers) => 0)
            (check (alist-ref/0 st 'inflight-tickets) => 0)
            (check (alist-ref/0 st 'inflight-arena-slots) => 0))
          (finally
            (close-staging-transport-endpoint! ep)))))

    (test-case "5. Law-3 fail-closed, oversize gate, commit-barrier safety, and outside-prompt sync fallback"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((ep    (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
             (sched (create-staging-nm-async-scheduler ep))
             (pay   (make-tagged-u8 256 #x55)))
        (try
          ;; Law-3 > 105 mnats rejected pre-slot.
          (let ((r1 (staging-nm-async-send-capsule!
                      sched +staging-kind-probe-256b+ 0 1 6001 106 pay 256 0 0)))
            (check (staging-tx-receipt-status r1) => 'fail-closed-law3)
            (check (staging-tx-receipt-route r1) => 'rejected))
          ;; Oversize payload rejected pre-slot.
          (let ((r2 (staging-nm-async-send-capsule!
                      sched +staging-kind-probe-256b+ 0 1 6002 10 pay 512 0 0)))
            (check (staging-tx-receipt-status r2) => 'fail-closed-oversize)
            (check (staging-tx-receipt-route r2) => 'rejected))
          ;; Outside prompt -> sync fallback.
          (check (staging-nm-scheduler-active? sched) => #f)
          (let ((r3 (staging-nm-async-send-capsule!
                      sched +staging-kind-probe-256b+ 0 1 6003 10 pay 256 0 0)))
            (check (staging-tx-receipt-status r3) => 'ok-fast)
            (check (alist-ref/0 (staging-nm-scheduler-stats sched) 'sync-fallbacks) => 1))
          ;; Inside prompt + unbypassable commit barrier -> NEVER shifts, clean sync fallback!
          (let ((r4 (staging-nm-scheduler-run-actor!
                      sched
                      (lambda ()
                        (with-commit-barrier 'sse-wire-flush
                          (lambda ()
                            (check (staging-nm-scheduler-active? sched) => #f)
                            (check (staging-nm-scheduler-overlap-admissible? 50 120) => #f)
                            (staging-nm-async-send-capsule!
                              sched +staging-kind-probe-256b+ 1 1 6004 10 pay 256 0 0)))))))
            (check (staging-tx-receipt-status r4) => 'ok-fast)
            (check (alist-ref/0 (staging-nm-scheduler-stats sched) 'sync-fallbacks) => 2))
          (let ((st (staging-nm-scheduler-stats sched)))
            (check (alist-ref/0 st 'parked-fibers) => 0)
            (check (alist-ref/0 st 'inflight-tickets) => 0)
            (check (alist-ref/0 st 'inflight-arena-slots) => 0))
          (finally
            (close-staging-transport-endpoint! ep)))))

    (test-case "6. True Multi-Core N:M SMP storm: 8 carriers x 256 SRFI-226 async fibers with 0 pinned carriers"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((ep        (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
             (sched     (create-staging-nm-async-scheduler ep))
             (n-thr     8)
             (per-thr   32)
             (total     (fx* n-thr per-thr))
             (ok-af     (make-atomic-fxbox 0))
             (rej-af    (make-atomic-fxbox 0))
             (dbl-af    (make-atomic-fxbox 0))
             (done-afs  (let mk ((i 0) (v (make-vector total #f)))
                          (if (fx>= i total)
                            v
                            (begin (vector-set! v i (make-atomic-fxbox 0)) (mk (fx+ i 1) v)))))
             (t0        (time->seconds (current-time))))
        (try
          (let ((threads
                  (let mk ((tid 0) (acc '()))
                    (if (fx>= tid n-thr)
                      acc
                      (mk (fx+ tid 1)
                          (cons
                            (spawn
                              (lambda ()
                                (let ((p0 (make-tagged-u8 512 (fx+ #x60 tid)))
                                      (p1 (make-tagged-u8 8192 (fx+ #x70 tid))))
                                  (let lp ((i 0))
                                    (when (fx< i per-thr)
                                      (let* ((gid  (fx+ (fx* tid per-thr) i))
                                             (pay  (if (fx= (fxand i 1) 0) p0 p1))
                                             (plen (u8vector-length pay))
                                             (peer (fxmodulo (fx+ tid i) 16))
                                             (eseq (fx+ 70000 gid)))
                                        (staging-nm-scheduler-run-actor!
                                          sched
                                          (lambda ()
                                            (let* ((rcpt (staging-nm-async-send-capsule!
                                                           sched +staging-kind-pd-capsule+ peer 1
                                                           eseq 25 pay plen 0 0))
                                                   (prev (atomic-fxbox-fetch-add!
                                                           (:- (vector-ref done-afs gid) AtomicFxBox)
                                                           1 (memory-order acquire-release))))
                                              (when (fx> prev 0)
                                                (atomic-fxbox-fetch-add! dbl-af 1 (memory-order relaxed)))
                                              (if (eq? (staging-tx-receipt-route rcpt) 'rejected)
                                                (atomic-fxbox-fetch-add! rej-af 1 (memory-order relaxed))
                                                (atomic-fxbox-fetch-add! ok-af 1 (memory-order relaxed)))))))
                                      ;; Interleave cooperative VSync harvest on every carrier!
                                      (when (fx= (fxand i 3) 3)
                                        (staging-nm-scheduler-harvest-quantum! sched #f 16))
                                      (lp (fx+ i 1)))))))
                            acc))))))
            (for-each thread-join! threads))
          (staging-nm-scheduler-drain-until-idle! sched #f 256)
          (let* ((dt-s (max 0.0001 (- (time->seconds (current-time)) t0)))
                 (st   (staging-nm-scheduler-stats sched)))
            (check (atomic-fxbox-ref ok-af (memory-order acquire)) => total)
            (check (atomic-fxbox-ref rej-af (memory-order acquire)) => 0)
            (check (atomic-fxbox-ref dbl-af (memory-order acquire)) => 0)
            (check (alist-ref/0 st 'pinned-carriers) => 0)
            (check (alist-ref/0 st 'parked-fibers) => 0)
            (check (alist-ref/0 st 'inflight-tickets) => 0)
            (check (alist-ref/0 st 'inflight-arena-slots) => 0)
            (displayln "NM_SRFI226_ASYNC_SCHEDULER_THROUGHPUT fibers=" total
                       " suspended=" (alist-ref/0 st 'suspended-total)
                       " resumed=" (alist-ref/0 st 'resumed-total)
                       " ip_hops=" (alist-ref/0 st 'ip-async-hops)
                       " quanta=" (alist-ref/0 st 'harvest-quanta)
                       " ops_per_s=" (inexact->exact (floor (/ total dt-s)))))
          (finally
            (close-staging-transport-endpoint! ep)))))))
