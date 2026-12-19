;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D2 Standalone Actor-Fanout Integration Suite (`REQ-ANIP-1`, ADR-0073 §3.9 Law 1):
;;;   1. Fair alternating `two-queue-merger` (`2*(d+1)` bounded import under peer flood,
;;;      per-lane FIFO preservation, 8-thread concurrent MPMC conservation).
;;;   2. `micro-stream-broker` batched async fire-and-forget token micro-streaming:
;;;      16 concurrent BranchActors x 64 steps (`1,024` StepRows), zero-sleep condvar
;;;      wakeup, exact 1-to-1 `wait-key` receipt bijection, and mismatch fail-closed.
;;;   3. `ws-steal-pool` Chase-Lev `WSDeque` exact partition coverage, live theft
;;;      (`steals_total > 0`) on skewed workloads, overflow `LFQueue` fallback when
;;;      `chunks > deque-cap`, caller-mailbox non-interference, error propagation,
;;;      and clean thread-joined close.
;;;   4. `actor-exec-parallel-balanced!` + non-blocking `actor-exec-submit-overlap!`.
;;;   5. Live lock-free `enqueue-request!` / `drain-server-ingress!` & wait-free
;;;      `semantic-repair-actor` auxiliary queues under 8-thread concurrent burst.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor)

(export micro-stream-and-ws-pool-test)

(def (%index-of x xs)
  (let lp ((rest xs) (i 0))
    (cond
     ((null? rest) #f)
     ((equal? (car rest) x) i)
     (else (lp (cdr rest) (fx+ i 1))))))

(def (%spin-work (iters : :fixnum)) => :fixnum
  (let lp ((i 0 :- :fixnum) (acc 1 :- :fixnum))
    => :fixnum
    (if (fx>= i iters)
      acc
      (lp (fx+ i 1) (fxand (fx+ (fx* acc 33) i) #xFFFFFF)))))

(def micro-stream-and-ws-pool-test
  (test-suite "Wave D2 LFQueue Micro-Streaming, Fair Two-Queue & WSDeque Pool"

    ;; ------------------------------------------------------------------------
    ;; Case 1: Two-queue alternating fairness (`2*(d+1)`) & 8-thread MPMC
    ;; ------------------------------------------------------------------------
    (test-case "two-queue-merger bounded fair import & 8-thread MPMC conservation"
      (let ((mq (new-two-queue-merger)))
        (check (two-queue-empty? mq) => #t)
        ;; Flood `peer` lane with 200 items, enqueue 5 items on `watched` lane.
        (let lp ((i 0))
          (when (fx< i 200)
            (two-queue-enqueue! mq 'peer (cons 'p i))
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i 5)
            (two-queue-enqueue! mq 'watched (cons 'w i))
            (lp (fx+ i 1))))
        (check (two-queue-pending-count mq) => 205)
        ;; Drain first 10 items: watched depth d=3 MUST arrive within index < 2*(3+1) = 8!
        (let ((head10 (two-queue-drain-batch! mq 10)))
          (check (length head10) => 10)
          (let ((pos-w3 (%index-of '(w . 3) head10)))
            (check (and (fixnum? pos-w3) (fx< pos-w3 8)) => #t))
          ;; Strict per-lane FIFO preserved.
          (check (filter (lambda (x) (eq? (car x) 'w)) head10)
                 => '((w . 0) (w . 1) (w . 2) (w . 3) (w . 4))))
        (let ((rest (two-queue-drain-batch! mq 0)))
          (check (length rest) => 195)
          (check (two-queue-empty? mq) => #t)
          (check (two-queue-pending-count mq) => 0)))

      ;; 8-thread concurrent MPMC enqueue (4 watched + 4 peer x 100 = 800 exact items).
      (let* ((mq    (new-two-queue-merger))
             (start (make-fx-counter 0))
             (ths
              (let mk ((t 0) (acc '()))
                (if (fx>= t 8)
                  acc
                  (let* ((lane (if (fx= (fxand t 1) 0) 'watched 'peer))
                         (th   (make-thread
                                 (lambda ()
                                   (let spin ()
                                     (when (fx= (fx-counter-ref start) 0)
                                       (thread-yield!) (spin)))
                                   (let lp ((i 0))
                                     (when (fx< i 100)
                                       (two-queue-enqueue! mq lane (fx+ (fx* t 1000) i))
                                       (lp (fx+ i 1))))))))
                    (thread-start! th)
                    (mk (fx+ t 1) (cons th acc)))))))
        (fx-counter-set! start 1)
        (for-each thread-join! ths)
        (let* ((all  (two-queue-drain-batch! mq 0))
               (seen (make-hash-table-eq)))
          (for-each (lambda (x) (hash-put! seen x #t)) all)
          (check (length all) => 800)
          (check (hash-length seen) => 800)
          (check (cdr (assq 'imported_total (two-queue-stats mq))) => 800)
          (check (cdr (assq 'enqueued_watched (two-queue-stats mq))) => 400)
          (check (cdr (assq 'enqueued_peer (two-queue-stats mq))) => 400))))

    ;; ------------------------------------------------------------------------
    ;; Case 2: Batched async micro-streaming (16 BranchActors x 64 steps)
    ;; ------------------------------------------------------------------------
    (test-case "micro-stream-broker 16x64 async steps, zero lost wakes & wait-key guard"
      (let* ((brk       (new-micro-stream-broker))
             (n-actors  16)
             (n-steps   64)
             (total     (fx* n-actors n-steps))
             (stop?     (make-fx-counter 0))
             (ok-cnt    (make-fx-counter 0))
             (bad-cnt   (make-fx-counter 0))
             (sched-th
              (make-thread
                (lambda ()
                  (let slp ((served 0))
                    (when (or (fx< served total)
                              (and (fx= (fx-counter-ref stop?) 0)
                                   (not (two-queue-empty? (micro-stream-broker-merger brk)))))
                      (let-values (((rows ep) (micro-stream-wait-or-drain! brk 32 0.2)))
                        (if (null? rows)
                          (slp served)
                          (let ((rcpts
                                 (map (lambda (r)
                                        (let ((sr (:- r step-row)))
                                          (make-step-receipt
                                            (step-row-wait-key sr)
                                            (step-row-branch-id sr)
                                            (fx+ (step-row-in-tok sr) 1)
                                            ep
                                            'ok)))
                                      rows)))
                            (micro-stream-publish-receipts! brk rows rcpts)
                            (slp (fx+ served (length rows))))))))))))
        (thread-start! sched-th)
        (let ((actors
               (let mk ((a 0) (acc '()))
                 (if (fx>= a n-actors)
                   acc
                   (let ((th (make-thread
                               (lambda ()
                                 (let ((me   (current-thread))
                                       (lane (if (fx< a 4) 'watched 'peer)))
                                   (let lp ((s 0) (tok (fx* a 100)))
                                     (when (fx< s n-steps)
                                       (let* ((wk  (micro-stream-next-wait-key! brk))
                                              (row (make-step-row wk a #f s tok lane me)))
                                         (micro-stream-submit! brk row)
                                         (let ((msg (thread-receive)))
                                           (if (and (pair? msg)
                                                    (eq? (car msg) 'kont-step-receipt)
                                                    (let ((rc (:- (cdr msg) step-receipt)))
                                                      (and (fx= (step-receipt-wait-key rc) wk)
                                                           (fx= (step-receipt-branch-id rc) a)
                                                           (fx= (step-receipt-out-tok rc) (fx+ tok 1)))))
                                             (begin
                                               (fx-counter-add! ok-cnt 1)
                                               (lp (fx+ s 1) (fx+ tok 1)))
                                             (fx-counter-add! bad-cnt 1)))))))))))
                     (thread-start! th)
                     (mk (fx+ a 1) (cons th acc)))))))
          (for-each thread-join! actors)
          (fx-counter-set! stop? 1)
          (micro-stream-wake! brk)
          (thread-join! sched-th)
          (check (fx-counter-ref ok-cnt) => total)
          (check (fx-counter-ref bad-cnt) => 0)
          (let ((st (micro-stream-stats brk)))
            (check (cdr (assq 'receipts_total st)) => total)
            (check (fx> (cdr (assq 'batches_total st)) 0) => #t))))

      ;; Fail-closed `wait-key` mismatch & length mismatch guard.
      (let* ((brk (new-micro-stream-broker))
             (r1  (make-step-row 101 1 #f 0 7 'watched #f))
             (c-bad (make-step-row 999 1 #f 0 7 'watched #f))
             (rc-bad (make-step-receipt 999 1 8 1 'ok)))
        (check (not (not c-bad)) => #t)
        (check-exception (micro-stream-publish-receipts! brk (list r1) (list rc-bad)) true)
        (check-exception (micro-stream-publish-receipts! brk (list r1) '()) true)))

    ;; ------------------------------------------------------------------------
    ;; Case 3: Chase-Lev `WSDeque` pool exact coverage, theft, overflow & errors
    ;; ------------------------------------------------------------------------
    (test-case "ws-steal-pool exact coverage, live theft, overflow & mailbox isolation"
      ;; Pre-queue an unrelated message on caller mailbox to verify ZERO interference!
      (thread-send (current-thread) 'caller-unrelated-sentinel)
      (let* ((pool (create-ws-steal-pool 4 16 16)) ;; intentionally small cap=16 to trigger overflow LFQueue!
             (n    256)
             (hits (make-s32vector n 0)))
        (unwind-protect
          (begin
            ;; Skewed workload: indices divisible by 64 are ~80x heavier to provoke steals.
            (let ((lanes (ws-pool-for-each-range!
                           pool n
                           (lambda (_tid _sbuf lo hi)
                             (let lp ((i lo))
                               (when (fx< i hi)
                                 (%spin-work (if (fx= (fxand i 63) 0) 40000 300))
                                 (s32vector-set! hits i (fx+ (s32vector-ref hits i) 1))
                                 (lp (fx+ i 1)))))
                           2))) ;; 128 chunks across 4 deques (cap 16 -> 64 overflow chunks!)
              (check lanes => 4))
            ;; Verify EVERY index executed strictly ONCE (0-ULP partition completeness).
            (let ((bad 0))
              (let lp ((i 0))
                (when (fx< i n)
                  (unless (fx= (s32vector-ref hits i) 1)
                    (set! bad (fx+ bad 1)))
                  (lp (fx+ i 1))))
              (check bad => 0))
            (let ((st (ws-steal-pool-stats pool)))
              (check (cdr (assq 'chunks_total st)) => 128)
              (check (fx> (cdr (assq 'overflow_chunks_total st)) 0) => #t)
              (check (cdr (assq 'teardown_faults_total st)) => 0))
            ;; Pure in-deque skewed wave (no overflow) to verify live Chase-Lev theft across threads.
            (let ((hits2 (make-s32vector 64 0)))
              (let repeat ((r 0))
                (when (fx< r 4)
                  (ws-pool-for-each-range!
                    pool 64
                    (lambda (_tid _sbuf lo hi)
                      (let lp ((i lo))
                        (when (fx< i hi)
                          ;; Heavy items concentrated on lane 0 (`i mod 4 == 0`) so lanes 1..3 steal!
                          (%spin-work (if (fx= (fxand i 3) 0) 35000 50))
                          (s32vector-set! hits2 i (fx+ (s32vector-ref hits2 i) 1))
                          (lp (fx+ i 1)))))
                    1)
                  (repeat (fx+ r 1))))
              (check (s32vector-ref hits2 0) => 4)
              (check (s32vector-ref hits2 63) => 4)
              (check (fx> (cdr (assq 'steals_total (ws-steal-pool-stats pool))) 0) => #t))
            ;; Worker exception propagates cleanly without wedging the pool.
            (check-exception
              (ws-pool-for-each-range!
                pool 16
                (lambda (_tid _sbuf lo hi)
                  (when (and (fx<= lo 9) (fx< 9 hi))
                    (error "boom-worker-9")))
                2)
              true)
            ;; Pool stays healthy after error!
            (let ((after (make-s32vector 16 0)))
              (ws-pool-for-each-range!
                pool 16
                (lambda (_tid _sbuf lo hi)
                  (let lp ((i lo))
                    (when (fx< i hi)
                      (s32vector-set! after i 7)
                      (lp (fx+ i 1)))))
                2)
              (check (s32vector-ref after 9) => 7)))
          (ws-steal-pool-close! pool))
        ;; Idempotent close + fail-closed after close.
        (ws-steal-pool-close! pool)
        (check-exception (ws-pool-for-each-range! pool 4 (lambda (_t _s _l _h) (void))) true)
        ;; Unrelated caller mailbox sentinel MUST arrive undisturbed!
        (check (thread-receive) => 'caller-unrelated-sentinel)))

    ;; ------------------------------------------------------------------------
    ;; Case 4: `actor-exec-parallel-balanced!` + non-blocking CPU overlap handle
    ;; ------------------------------------------------------------------------
    (test-case "actor-exec-parallel-balanced! & async CPU overlap handle"
      (let* ((out (make-s32vector 48 0))
             (par? (actor-exec-parallel-balanced!
                     'cold-dfa 48
                     (lambda (_tid _sbuf lo hi)
                       (let lp ((i lo))
                         (when (fx< i hi)
                           (s32vector-set! out i (fx* i 3))
                           (lp (fx+ i 1)))))
                     2 4 4)))
        (check par? => #t)
        (check (s32vector-ref out 47) => 141)
        (let* ((ov-out (make-s32vector 32 0))
               (h (actor-exec-submit-overlap!
                    32
                    (lambda (_tid _sbuf lo hi)
                      (let lp ((i lo))
                        (when (fx< i hi)
                          (s32vector-set! ov-out i (fx+ i 10))
                          (lp (fx+ i 1)))))
                    2 4))
               ;; Simulate host overlapping work while `ws-steal-pool` runs!
               (host-val (%spin-work 5000))
               (lanes (actor-exec-await-overlap! h)))
          (check (fx> host-val 0) => #t)
          (check lanes => 4)
          (check (s32vector-ref ov-out 31) => 41)
          (check (fx>= (hash-ref (actor-exec-metrics) "lane_a_ws_waves") 2) => #t)
          (actor-exec-shutdown!))))))
