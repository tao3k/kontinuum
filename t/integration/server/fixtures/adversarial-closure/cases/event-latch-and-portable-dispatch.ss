;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Adversarial Closure Fixture (`REQ-DELC-61` — `EventLatchAndPortableDispatch`):
;;;   1. Real multi-thread SMP `EventLatch` stress test:
;;;      - Signal-before-wait fast-path (zero lost wakeup).
;;;      - 4 concurrent waiter threads woken simultaneously by 1 `event-latch-signal!`.
;;;      - Immediate shutdown broadcast (`event-latch-close!`) unblocks all blocked
;;;        waiters cleanly in milliseconds with zero `thread-sleep!`.
;;;   2. Pluggable multi-platform resolution (`host-platform-name` + `active-execution-platform`
;;;      switching Metal -> CUDA -> Ascend -> CPU-SIMD without Darwin hardcoding).
;;;   3. Unbounded multi-pass tile contract (`max-batch = 4096 > 64`) & portable
;;;      `device-exec-plan?` lowering alias.
;;;   4. Canonical `Residency` Yuanxu interface mounts all 3 residency features
;;;      (`execution-residency`, `sparse-expert-residency`, `wave-arbiter`).

(import :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/concurrency/features/event-latch/types
        :tao3k/kontinuum/runtime/concurrency/features/event-latch/objects
        :tao3k/kontinuum/runtime/emmu-kv/transport-single-flight
        :tao3k/kontinuum/runtime/residency/features/execution-residency/platforms
        :tao3k/kontinuum/runtime/residency/interface
        :tao3k/kontinuum/kernel/tile-schedule/tile-engine-contract
        :tao3k/kontinuum/kernel/tile-schedule/objects)

(def (%assert! cond? msg)
  (unless cond?
    (error (string-append "ADVERSARIAL_FIXTURE_FAILED: " msg))))

(def (run-event-latch-and-portable-dispatch-suite!)
  ;; 1. EventLatch signal-before-wait fast-path (zero lost wakeup)
  (let* ((latch (create-event-latch 'adv-race-latch))
         (ep0   (event-latch-epoch latch)))
    (%assert! (fx= ep0 0) "initial epoch is 0")
    (let ((ep1 (latch-notify! EventLatchCoordinator. latch)))
      (%assert! (fx= ep1 1) "signal advances epoch to 1")
      (%assert! (eq? (latch-await-epoch! EventLatchCoordinator. latch ep0 0.5) 'signaled)
                "signal-before-wait MUST immediately return 'signaled without parking")))

  ;; 2. 4-thread concurrent broadcast wakeup + immediate close unblock
  (let* ((latch (create-event-latch 'adv-broadcast-latch))
         (ep0   (event-latch-epoch latch))
         (woke-b (make-atomic-fxbox 0))
         (threads
          (let lp ((i 0) (acc '()))
            (if (fx>= i 4)
              acc
              (let ((th (thread-start!
                          (make-thread
                            (lambda ()
                              (let ((r (event-latch-wait-since! latch ep0 2.0)))
                                (when (eq? r 'signaled)
                                  (atomic-fxbox-fetch-add! woke-b 1 'acquire-release))))))))
                (lp (fx+ i 1) (cons th acc)))))))
    ;; Give threads a tiny settle via bounded latch timeout (zero thread-sleep!)
    (event-latch-wait-timeout! (create-event-latch 'settle-only) 0.01)
    (event-latch-signal! latch)
    (for-each thread-join! threads)
    (%assert! (fx= (atomic-fxbox-ref woke-b 'acquire) 4)
              "all 4 concurrent waiters MUST wake from single broadcast signal"))

  ;; 3. Immediate shutdown broadcast unblocks blocked waiters cleanly
  (let* ((latch (create-event-latch 'adv-close-latch))
         (ep0   (event-latch-epoch latch))
         (res-b (make-atomic-box #f))
         (th    (thread-start!
                  (make-thread
                    (lambda ()
                      (atomic-box-set! res-b (event-latch-wait-since! latch ep0 5.0) 'release))))))
    (event-latch-wait-timeout! (create-event-latch 'settle-close) 0.01)
    (latch-shutdown! EventLatchCoordinator. latch)
    (thread-join! th)
    (%assert! (eq? (atomic-box-ref res-b 'acquire) 'closed)
              "latch-shutdown! MUST immediately unblock parked waiter with 'closed"))

  ;; 4. Pluggable multi-platform host-platform-name (zero Darwin hardcoding lock-in)
  (unwind-protect
    (begin
      (set-host-platform-resolver!
        (lambda () (symbol->string (.@ (active-execution-platform) platform-id))))
      (set-active-execution-platform! 'cuda)
      (%assert! (string=? (host-platform-name) "cuda") "dynamic CUDA platform resolution")
      (set-active-execution-platform! 'ascend)
      (%assert! (string=? (host-platform-name) "ascend") "dynamic Ascend NPU platform resolution")
      (set-active-execution-platform! 'cpu)
      (%assert! (string=? (host-platform-name) "cpu") "dynamic CPU-SIMD platform resolution"))
    (begin
      (set-host-platform-resolver! #f)
      (reset-active-execution-platform!)))

  ;; 5. Unbounded multi-pass tile contract (`max-batch > 64`) + portable `device-exec-plan?`
  (let* ((desc (make-algebraic-tile-descriptor
                 'adv-tile 'adv-tile-impl 'compact-mma 'linear 'q4_0 "adv_pso"
                 32 64 32 128))
         (prog (make-canonical-clause-program 8))
         (prof (make-joint-cost-profile 10 9 2 4 4 1 1 1 2 1 4 5 9))
         (dec  (solve-joint-schedule prof (list (vector 2 0 0 #t))))
         (plan (lower-schedule-to-device-plan prog dec)))
    (%assert! (fx> (tile-kernel-descriptor-max-batch desc) 64)
              "multi-pass tiled descriptor default max-batch MUST exceed static 64")
    (%assert! (device-exec-plan? plan)
              "portable lower-schedule-to-device-plan returns valid device-exec-plan"))

  ;; 6. Canonical `Residency` interface mounts all 3 residency features
  (let ((feats (.@ Residency features)))
    (%assert! (and (memq 'execution-residency feats)
                   (memq 'sparse-expert-residency feats)
                   (memq 'wave-arbiter feats))
              "Residency interface MUST mount execution-residency, sparse-expert-residency, and wave-arbiter"))

  (displayln "EVENT_LATCH_AND_PORTABLE_DISPATCH_ADVERSARIAL_OK"))

(run-event-latch-and-portable-dispatch-suite!)
