;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Blue Adversarial Closure Fixture for EventDrivenEvolutionFabric (`REQ-DELC-70`).

(import :std/sync/threads
        :std/sync/atomic
        :tao3k/kontinuum/reasoning/evolution/features/event-driven-wire-guard/objects)

(def (assert! cond msg)
  (unless cond (error "ASSERTION FAILED" msg)))

;; 1. Zero-sleep EventLatch waiter: bounded timeout AND immediate wakeup on signal
(let ((w1 (create-latch-waiter-entry 'test-timeout)))
  (assert! (not (latch-waiter-await! w1 0.015)) "un-signaled waiter times out cleanly")
  (assert! (not (latch-waiter-signaled? w1)) "still unsignaled after timeout"))

(let ((w2 (create-latch-waiter-entry 'test-wake)))
  (let ((signaler (spawn (lambda ()
                           (thread-yield!)
                           (latch-waiter-signal! w2)))))
    (assert! (latch-waiter-await! w2 1.0) "signaled waiter wakes immediately without sleep")
    (thread-join! signaler)
    (assert! (latch-waiter-signaled? w2) "waiter marked signaled")))

;; 2. Bounded monotone exponential backoff invariants
(let ((b0 (wire-guard-backoff-ms 15 250 0))
      (b1 (wire-guard-backoff-ms 15 250 1))
      (b2 (wire-guard-backoff-ms 15 250 2))
      (b9 (wire-guard-backoff-ms 15 250 9)))
  (assert! (fx= b0 15) "attempt 0 = 15ms")
  (assert! (fx= b1 30) "attempt 1 = 30ms")
  (assert! (fx= b2 60) "attempt 2 = 60ms")
  (assert! (fx= b9 250) "attempt 9 capped at 250ms")
  (assert! (and (fx<= b0 b1) (fx<= b1 b2) (fx<= b2 b9)) "monotone backoff"))

;; 3. Red-Team Hostile Packet Storm DoS: 200 concurrent disconnect requests for 2 DIDs -> bounded <= 2 workers!
(let* ((g (create-evolution-wire-guard 10 200 15))
       (disc-calls (make-atomic-fxbox 0))
       (peak-active (make-atomic-fxbox 0)))
  (let lp ((i 0))
    (when (fx< i 100)
      (wire-guard-schedule-disconnect! g "did:hostile:1"
        (lambda () (atomic-fxbox-fetch-add! disc-calls 1 (memory-order relaxed))))
      (wire-guard-schedule-disconnect! g "did:hostile:2"
        (lambda () (atomic-fxbox-fetch-add! disc-calls 1 (memory-order relaxed))))
      (let ((cur (wire-guard-active-disconnectors g)))
        (assert! (fx<= cur 2) "active disconnect workers NEVER exceed distinct DIDs (2)!"))
      (lp (fx+ i 1))))
  (assert! (fx>= (wire-guard-coalesced-disconnects g) 190) "hostile storm coalesced via CAS dedup")
  ;; Wait cleanly for the 2 deduplicated disconnect workers to complete via EventLatch
  (let ((wait-g (create-evolution-wire-guard 10 50 10)))
    (let lp ((k 0))
      (when (and (fx< k 30) (fx> (wire-guard-active-disconnectors g) 0))
        (wire-guard-wait-backoff! wait-g 0)
        (lp (fx+ k 1)))))
  (assert! (fx= (wire-guard-active-disconnectors g) 0) "all disconnect workers drained cleanly")
  (assert! (fx<= (atomic-fxbox-ref disc-calls (memory-order acquire)) 4) "dedup prevented thread flood"))

;; 4. Red-Team Stop-Cancellation: long 5s backoff wakes IMMEDIATELY when wire-guard-stop! fires
(let* ((g (create-evolution-wire-guard 5000 5000 10))
       (result-box (make-atomic-fxbox 99))
       (t0 (time->seconds (current-time)))
       (waiter (spawn (lambda ()
                        (let ((ok? (wire-guard-wait-backoff! g 0)))
                          (atomic-fxbox-set! result-box (if ok? 1 0) (memory-order release)))))))
  (thread-yield!)
  (assert! (wire-guard-stop! g) "first stop! returns #t")
  (assert! (not (wire-guard-stop! g)) "second stop! idempotent #f")
  (thread-join! waiter)
  (let ((dt (- (time->seconds (current-time)) t0)))
    (assert! (fx= (atomic-fxbox-ref result-box (memory-order acquire)) 0) "backoff cancelled by stop!")
    (assert! (< dt 1.0) "stop cancellation must be immediate (< 1s, not 5s)")
    (assert! (not (wire-guard-schedule-disconnect! g "did:after-stop" (lambda () (void))))
             "post-stop disconnect schedule rejected fail-closed")
    (let ((st (wire-guard-stats g)))
      (assert! (fx= (cdr (assq 'sleep-calls st)) 0) "zero thread-sleep! calls")
      (assert! (fx= (cdr (assq 'condvars st)) 0) "zero condvars"))))

(displayln "EVENT_DRIVEN_EVOLUTION_FABRIC_ADVERSARIAL_OK")
