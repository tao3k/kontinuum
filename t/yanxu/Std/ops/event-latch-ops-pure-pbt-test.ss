;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Test Suite for:
;;;   - `std/ops/event-latch-ops.ss`
;;; Exercises monotonic lock-free epoch signaling, capture-before-check zero lost
;;; wakeups across concurrent waiters, idempotent close broadcast, predicate wait,
;;; bounded timeout wait, and `EventLatchCoordinator.` MOP dispatch.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/event-latch-ops
        :tao3k/kontinuum/std/contracts/objects)

(export event-latch-ops-pure-pbt-test)

(def event-latch-ops-pure-pbt-test
  (test-suite "Std.Ops Lock-Free Completion-Chain EventLatch PBT"

    (test-case "1. Monotonic epoch signaling, fast-path wait, bounded timeout & idempotent close"
      (let ((latch (create-event-latch 'pbt-latch-basic)))
        (check (event-latch? latch) => #t)
        (check (event-latch-epoch latch) => 0)
        (check (event-latch-closed? latch) => #f)
        ;; Timed wait on unchanged epoch returns 'timeout cleanly
        (check (event-latch-wait-since! latch 0 0.005) => 'timeout)
        (check (event-latch-wait-timeout! latch 0.005) => 'timeout)
        ;; Signal increments epoch monotonically and wakes wait-since fast path immediately
        (check (event-latch-signal! latch) => 1)
        (check (event-latch-signal! latch) => 2)
        (check (event-latch-epoch latch) => 2)
        (check (event-latch-wait-since! latch 0 0.05) => 'signaled)
        (check (event-latch-wait-since! latch 1 0.05) => 'signaled)
        ;; Waiting for a future epoch (> current epoch) on an open latch MUST timeout, never spuriously signal!
        (check (event-latch-wait-since! latch 999 0.005) => 'timeout)
        ;; EventLatchCoordinator. MOP dispatch
        (check (latch-notify! EventLatchCoordinator. latch) => 3)
        (check (latch-await-epoch! EventLatchCoordinator. latch 2 0.05) => 'signaled)
        (check (pair? (member 'zero-lost-wakeup-capture-before-check
                              (engine-capabilities EventLatchCoordinator.)))
               => #t)
        ;; Idempotent close returns #t once, #f thereafter, and unblocks wait-since as 'closed
        (check (latch-shutdown! EventLatchCoordinator. latch) => #t)
        (check (event-latch-close! latch) => #f)
        (check (event-latch-closed? latch) => #t)
        (check (event-latch-wait-since! latch 999 0.05) => 'closed)
        (let ((st (event-latch-stats latch)))
          (check (cdr (assq 'closed? st)) => #t)
          (check (cdr (assq 'signals st)) => 3)
          (check (fx>= (cdr (assq 'wakeups st)) 4) => #t))))

    (test-case "2. Concurrent waiter wakeup & predicate wait under signal and close"
      (let* ((latch (create-event-latch 'pbt-latch-concurrent))
             (flag  (make-atomic-fxbox 0))
             (res-b (make-atomic-box #f))
             (w     (spawn
                      (lambda ()
                        (let ((ok (event-latch-wait-predicate!
                                    latch
                                    (lambda () (fx= (atomic-fxbox-ref flag 'acquire) 1))
                                    1.0
                                    0.05)))
                          (atomic-box-set! res-b ok 'release))))))
        ;; Give spawned waiter a tiny quantum then flip predicate and signal
        (event-latch-wait-timeout! latch 0.005)
        (atomic-fxbox-set! flag 1 'release)
        (event-latch-signal! latch)
        (thread-join! w)
        (check (atomic-box-ref res-b 'acquire) => #t)
        ;; Predicate already true returns immediately; false predicate with short timeout returns #f
        (check (event-latch-wait-predicate! latch (lambda () #t) 0.05) => #t)
        (check (event-latch-wait-predicate! latch (lambda () #f) 0.005 0.002) => #f)
        ;; Close immediately unblocks predicate waiter with #f
        (let* ((latch2 (create-event-latch 'pbt-latch-close-wake))
               (out2   (make-atomic-box 'pending))
               (w2     (spawn
                         (lambda ()
                           (atomic-box-set!
                             out2
                             (event-latch-wait-since! latch2 0 1.0)
                             'release)))))
          (event-latch-wait-timeout! latch2 0.005)
          (check (event-latch-close! latch2) => #t)
          (thread-join! w2)
          (check (atomic-box-ref out2 'acquire) => 'closed)
          (check (event-latch-wait-predicate! latch2 (lambda () #f) 0.05) => #f))))))
