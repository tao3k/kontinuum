;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/actor_direct_forward_dispatch_spec.qnt` directly to REAL
;;; production Gerbil module:
;;;   - `runtime/concurrency/features/actor-dispatch-pool/pool.ss`
;;;
;;; Replays every Quint-generated ITF trace (`--batch-traces` ready) against a
;;; live `actor-dispatch-pool` and live `direct-forward-target` records,
;;; plus runs boundary & multi-thread concurrency probes emitting `[REFUTE-PROBE]`.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/actor
        :std/sync/atomic
        :std/sync/completion
        :gerbil/runtime/thread
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
                 probe-adaptive-actor-hardware adaptive-hardware-sample-pcores)
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool)

(include "itf-harness.ss")

(def (alist-ref xs key default)
  (let ((p (assq key xs))) (if p (cdr p) default)))

(def (replay-itf-trace! path)
  (let* ((states (read-itf-states path))
         (pool   (start-actor-dispatch-pool! 'itf-dfd-pool workers: 2))
         (fwd0   (make-direct-forward-target-record #f 10
                   transform: (lambda (m) (cons 'ok m))
                   on-disconnect: (lambda (m) (cons 'disc m))))
         (fwd1   (make-direct-forward-target-record #f 20
                   transform: (lambda (m) (cons 'ok m))
                   on-disconnect: (lambda (m) (cons 'disc m))))
         (prev-adm    0)
         (prev-ok     0)
         (prev-err    0)
         (prev-rej    0)
         (prev-closed #f)
         (prev-f-del  (vector 0 0))
         (prev-f-dup  (vector 0 0))
         (prev-f-stl  (vector 0 0))
         (pending-gates '()))
    (unwind-protect
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st       (car xs))
                 (q-closed (if (jref st "poolClosed") #t #f))
                 (q-adm    (jint (jref st "poolAdmitted")))
                 (q-ok     (jint (jref st "poolSettledOk")))
                 (q-err    (jint (jref st "poolSettledErr")))
                 (q-rej    (jint (jref st "poolRejectedClosed")))
                 (q-del-m  (jref st "fwdDeliveredCnt"))
                 (q-dup-m  (jref st "fwdDupSuppressed"))
                 (q-stl-m  (jref st "fwdStaleRejected"))
                 (q-fst-m  (jref st "fwdState")))
            ;; Domain A transitions:
            (when (and (> q-adm prev-adm) (not prev-closed))
              (let ((gate (make-completion 'itf-work-gate))
                    (done (make-completion 'itf-work-done)))
                (set! pending-gates (append pending-gates (list (cons gate done))))
                (assert-eq! 'submit-open
                  (actor-dispatch-pool-submit-reply!
                    pool #f
                    (lambda ()
                      (let ((mode (completion-wait! gate)))
                        (completion-try-post! done mode)
                        (when (eq? mode 'fault) (error "injected-worker-fault"))
                        'ok-val)))
                  #t)))
            (when (> q-ok prev-ok)
              (when (pair? pending-gates)
                (let ((gd (car pending-gates)))
                  (set! pending-gates (cdr pending-gates))
                  (completion-try-post! (car gd) 'ok)
                  (completion-wait! (cdr gd)))))
            (when (> q-err prev-err)
              (when (pair? pending-gates)
                (let ((gd (car pending-gates)))
                  (set! pending-gates (cdr pending-gates))
                  (completion-try-post! (car gd) 'fault)
                  (completion-wait! (cdr gd)))))
            (when (and q-closed (not prev-closed))
              ;; Release any still-gated items before synchronous close so Drain-Before-Stop completes.
              (for-each (lambda (gd)
                          (completion-try-post! (car gd) 'ok)
                          (completion-wait! (cdr gd)))
                        pending-gates)
              (set! pending-gates '())
              (actor-dispatch-pool-close! pool)
              (assert-eq! 'pool-closed-now (actor-dispatch-pool-closed? pool) #t)
              (assert-eq! 'pool-inflight-zero (actor-dispatch-pool-inflight pool) 0))
            (when (> q-rej prev-rej)
              (assert-eq! 'submit-closed-fail
                (actor-dispatch-pool-submit-reply! pool #f (lambda () 'never))
                #f))
            ;; Domain B transitions (Targets 0 & 1):
            (for-each
              (lambda (ti)
                (let* ((tgt  (if (= ti 0) fwd0 fwd1))
                       (seq  (if (= ti 0) 10 20))
                       (ndel (jint (jmap-int-ref q-del-m ti 0)))
                       (ndup (jint (jmap-int-ref q-dup-m ti 0)))
                       (nstl (jint (jmap-int-ref q-stl-m ti 0)))
                       (fst  (jmap-int-ref q-fst-m ti "idle")))
                  (when (> nstl (vector-ref prev-f-stl ti))
                    (direct-forward-invoke-callback! tgt 999 'stale-msg))
                  (when (> ndel (vector-ref prev-f-del ti))
                    (direct-forward-invoke-callback!
                      tgt seq
                      (if (equal? fst "delivered_disconnect")
                        '(__kont_peer_disconnected . closed)
                        'normal-reply)))
                  (when (> ndup (vector-ref prev-f-dup ti))
                    (direct-forward-invoke-callback! tgt seq 'dup-reply))
                  (let ((ts (direct-forward-target-stats tgt)))
                    (assert-eq! (list 'fwd-handled idx ti) (alist-ref ts 'handled #f) (= ndel 1))
                    (assert-eq! (list 'fwd-dup idx ti) (alist-ref ts 'suppressed-dup -1) ndup)
                    (assert-eq! (list 'fwd-stale idx ti) (alist-ref ts 'rejected-stale -1) nstl))
                  (vector-set! prev-f-del ti ndel)
                  (vector-set! prev-f-dup ti ndup)
                  (vector-set! prev-f-stl ti nstl)))
              '(0 1))
            ;; Pool counter parity check once settled:
            (let ((ps (actor-dispatch-pool-stats pool)))
              (assert-eq! (list 'pool-admitted idx) (alist-ref ps 'admitted -1) q-adm)
              (assert-eq! (list 'pool-rejected idx) (alist-ref ps 'rejected-closed -1) q-rej)
              (when (and q-closed (null? pending-gates))
                (assert-eq! (list 'pool-settled-total idx)
                  (+ (alist-ref ps 'settled-ok 0) (alist-ref ps 'settled-err 0))
                  q-adm)))
            (set! prev-adm q-adm)
            (set! prev-ok q-ok)
            (set! prev-err q-err)
            (set! prev-rej q-rej)
            (set! prev-closed q-closed)
            (loop (cdr xs) (+ idx 1)))))
      (begin
        (for-each (lambda (gd) (completion-try-post! (car gd) 'ok)) pending-gates)
        (actor-dispatch-pool-close! pool)))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): hardware-adaptive sizing laws, direct-call/forward & interface adapter
  (let ((w0 (compute-adaptive-dispatch-workers 8 4 0 32 #f))
        (w1 (compute-adaptive-dispatch-workers 8 4 1 32 #f))
        (w2 (compute-adaptive-dispatch-workers 8 4 2 32 #f))
        (wh (compute-adaptive-dispatch-workers 8 4 0 32 #t))
        (wc (compute-adaptive-dispatch-workers 64 16 0 4 #t))
        (wf (compute-adaptive-dispatch-workers 0 0 2 0 #f)))
    (assert-eq! 'sizing-p0 w0 8)
    (assert-eq! 'sizing-p1 w1 4)
    (assert-eq! 'sizing-p2 w2 2)
    (assert-eq! 'sizing-het wh 12)
    (assert-eq! 'sizing-cap wc 4)
    (assert-eq! 'sizing-floor wf 1)
    (assert-true! 'sizing-antitone (and (>= w0 w1) (>= w1 w2)))
    (assert-true! 'resolve-pos (>= (resolve-adaptive-dispatch-workers) 1))
    ;; On multi-core hosts, `resolve-adaptive-dispatch-workers` must honor `max-workers-cap > 1`
    ;; rather than clamping down to 1 (`fxmax 1 max-workers-cap` vs `fxmin`).
    (let ((hw (probe-adaptive-actor-hardware)))
      (assert-true! 'resolve-honors-cap-above-1
        (or (<= (adaptive-hardware-sample-pcores hw) 1)
            (> (resolve-adaptive-dispatch-workers) 1)))))
  ;; Direct call + async + direct-forward against live LocalActor
  (let* ((echo-rdy (make-completion 'echo-rdy))
         (echo-th  (spawn-actor
                     (lambda ()
                       (actor-local-state)
                       (completion-try-post! echo-rdy #t)
                       (let lp ()
                         (<- protocol: "/itf/echo/v1"
                             ('stop (--> 'bye))
                             (msg (--> (cons 'echo msg)) (lp)))))
                     '() 'itf-echo-actor #f))
         (echo-pr  (LocalActor echo-th)))
    (completion-wait! echo-rdy)
    (assert-eq! 'echo-alive (local-actor-alive? echo-pr) #t)
    (assert-eq! 'direct-call (actor-direct-call echo-pr 'ping "/itf/echo/v1" timeout: 2.0) '(echo . ping))
    (let ((c (actor-direct-call-async echo-pr 'pong "/itf/echo/v1" timeout: 2.0)))
      (assert-eq! 'direct-call-async (completion-wait! c) '(echo . pong)))
    (let ((fwd-ok? (actor-direct-forward-reply! echo-pr 'fwd "/itf/echo/v1" #f timeout: 2.0)))
      (assert-eq! 'direct-forward-ok fwd-ok? #t))
    (assert-eq! 'echo-stop (actor-direct-call echo-pr 'stop "/itf/echo/v1" timeout: 2.0) 'bye)
    (thread-join! echo-th 2.0))
  ;; Interface adapter, round-robin worker distribution & on-error callbacks
  (let* ((iface (make-actor-dispatch-pool-iface))
         (p2    (start-actor-dispatch-pool! 'itf-iface-pool workers: 2))
         (err-c (make-completion 'err-cb-done))
         (c1    (make-completion 'rr-1))
         (c2    (make-completion 'rr-2)))
    (assert-eq! 'worker-count (actor-dispatch-pool-worker-count p2) 2)
    (assert-true! 'iface-ok (and iface #t))
    (assert-eq! 'rr-sub-1
      (actor-dispatch-pool-submit-reply! p2 #f (lambda () (completion-try-post! c1 (current-thread)) 'ok))
      #t)
    (assert-eq! 'rr-sub-2
      (actor-dispatch-pool-submit-reply! p2 #f (lambda () (completion-try-post! c2 (current-thread)) 'ok))
      #t)
    (assert-true! 'rr-distinct-workers (not (eq? (completion-wait! c1) (completion-wait! c2))))
    (assert-eq! 'submit-err
      (actor-dispatch-pool-submit-reply!
        p2 #f (lambda () (error "boom"))
        on-error: (lambda (e) (completion-try-post! err-c 'handled) 'err-reply))
      #t)
    (assert-eq! 'err-handled (completion-wait! err-c) 'handled)
    (actor-dispatch-pool-close! p2)
    ;; Idempotent second close
    (actor-dispatch-pool-close! p2)
    (let ((s (actor-dispatch-pool-stats p2)))
      (assert-eq! 'p2-settled-err (alist-ref s 'settled-err 0) 1)
      (assert-eq! 'p2-inflight (alist-ref s 'in-flight -1) 0)))
  (emit-refute-probe! "boundary" "actor-direct-forward-dispatch:adaptive-sizing-drain-before-stop-and-seqno-cas")

  ;; Probe 2 (concurrency): 4 threads racing submit vs Drain-Before-Stop close + 4-thread DirectReplyPeer CAS storm
  (let* ((pool (start-actor-dispatch-pool! 'itf-conc-pool workers: 3))
         (tgt  (make-direct-forward-target-record #f 77
                 transform: (lambda (m) m)
                 on-disconnect: (lambda (m) m)))
         (wins (make-atomic-fxbox 0))
         (ts   (map (lambda (tid)
                      (spawn
                        (lambda ()
                          (let lp ((i 0))
                            (when (< i 30)
                              (when (actor-dispatch-pool-submit-reply!
                                      pool #f
                                      (lambda ()
                                        (when (= (modulo i 7) 0) (error "conc-fault"))
                                        (+ tid i)))
                                (atomic-fxbox-fetch-add! wins 1 (memory-order relaxed)))
                              (when (= i 15)
                                (actor-dispatch-pool-close! pool))
                              (direct-forward-invoke-callback! tgt (if (= (modulo i 3) 0) 999 77) 'reply)
                              (lp (+ i 1)))))))
                    '(0 1 2 3))))
    (for-each thread-join! ts)
    (actor-dispatch-pool-close! pool)
    (let ((ps (actor-dispatch-pool-stats pool))
          (fs (direct-forward-target-stats tgt)))
      (assert-eq! 'conc-closed (alist-ref ps 'closed #f) #t)
      (assert-eq! 'conc-inflight (alist-ref ps 'in-flight -1) 0)
      (assert-eq! 'conc-admitted (alist-ref ps 'admitted -1) (atomic-fxbox-ref wins (memory-order acquire)))
      (assert-eq! 'conc-settled (+ (alist-ref ps 'settled-ok 0) (alist-ref ps 'settled-err 0))
                  (alist-ref ps 'admitted -1))
      (assert-eq! 'conc-fwd-handled (alist-ref fs 'handled #f) #t)
      (assert-eq! 'conc-fwd-stale (alist-ref fs 'rejected-stale -1) 40)
      (assert-eq! 'conc-fwd-dup (alist-ref fs 'suppressed-dup -1) 79)))
  ;; Verify `actor-direct-forward-local!` assigns strictly monotonic distinct seqnos >= 1
  (let* ((seqs (box '()))
         (done (make-completion 'fwd-seq-done))
         (th   (spawn
                 (lambda ()
                   (let ((m1 (thread-receive))
                         (m2 (thread-receive)))
                     (let ((s1 (ReplyOption-seqno (Options-continue (Envelope-options m1))))
                           (s2 (ReplyOption-seqno (Options-continue (Envelope-options m2)))))
                       (set-box! seqs (list s1 s2))
                       (completion-try-post! done #t))))))
         (peer (LocalActor th)))
    (assert-eq! 'fwd-local-1 (actor-direct-forward-reply! peer 'req1 "proto" #f) #t)
    (assert-eq! 'fwd-local-2 (actor-direct-forward-reply! peer 'req2 "proto" #f) #t)
    (completion-wait! done)
    (thread-join! th)
    (let ((s1 (car (unbox seqs)))
          (s2 (cadr (unbox seqs))))
      (assert-true! 'fwd-seqno-strictly-monotonic (and (fx>= s1 1) (fx> s2 s1)))))
  (emit-refute-probe! "concurrency" "actor-direct-forward-dispatch:concurrent-admit-vs-drain-close-and-dup-cas-storm"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
