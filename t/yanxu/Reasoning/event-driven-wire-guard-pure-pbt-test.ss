;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for `reasoning/evolution/features/event-driven-wire-guard/objects.ss`:
;;;   1. `latch-waiter-entry` signal / idempotence / await timeout vs pre-signaled.
;;;   2. `wire-guard-backoff-ms` clamping, exact doubling, monotonicity, cap ceiling.
;;;   3. `wire-guard-stop!` idempotence & `wire-guard-wait-backoff!` active vs stopped cancellation.
;;;   4. `wire-guard-schedule-disconnect!` per-DID CAS deduplication, distinct DIDs,
;;;      unwind-protect cleanup on exception, fault counter, and post-stop rejection.
;;;   5. `wire-guard-stats`, `EventDrivenWireGuardPolicy.`, and `EnableEventDrivenWireGuard`.

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .@ .o)
        :tao3k/kontinuum/std/ops/event-latch-ops
        :tao3k/kontinuum/reasoning/evolution/features/event-driven-wire-guard/objects)

(export event-driven-wire-guard-pure-pbt-test)

(def event-driven-wire-guard-pure-pbt-test
  (test-suite "event-driven-wire-guard-pure-pbt-test"
    (test-case "latch-waiter-entry handles timeout, single-fire signal, and immediate pre-signaled await"
      (let ((w (create-latch-waiter-entry 'test-waiter)))
        (check (latch-waiter-signaled? w) => #f)
        (check (latch-waiter-await! w 0.002) => #f)
        (latch-waiter-signal! w)
        (latch-waiter-signal! w) ;; idempotent second signal
        (check (latch-waiter-signaled? w) => #t)
        (check (latch-waiter-await! w 0.002) => #t)))

    (test-case "wire-guard-backoff-ms is bounded, clamped, and monotone across arbitrary attempts"
      ;; Negative attempt -> base; non-positive base -> 1; cap < base -> base
      (check (wire-guard-backoff-ms 15 250 -5) => 15)
      (check (wire-guard-backoff-ms 0 50 0) => 1)
      (check (wire-guard-backoff-ms 40 10 3) => 40)
      ;; Exact doubling up to cap
      (check (wire-guard-backoff-ms 15 250 0) => 15)
      (check (wire-guard-backoff-ms 15 250 1) => 30)
      (check (wire-guard-backoff-ms 15 250 2) => 60)
      (check (wire-guard-backoff-ms 15 250 3) => 120)
      (check (wire-guard-backoff-ms 15 250 4) => 240)
      (check (wire-guard-backoff-ms 15 250 5) => 250)
      (check (wire-guard-backoff-ms 15 250 99) => 250)
      ;; Monotonicity + ceiling check
      (let lp ((a 0))
        (when (fx< a 20)
          (let ((cur (wire-guard-backoff-ms 15 250 a))
                (nxt (wire-guard-backoff-ms 15 250 (fx+ a 1))))
            (check (and (fx<= cur nxt) (fx<= nxt 250)) => #t))
          (lp (fx+ a 1)))))

    (test-case "wire-guard-stop! is idempotent and cancels wait-backoff! immediately"
      (let ((g (create-evolution-wire-guard 1 2 1))
            (g-def (create-evolution-wire-guard 15 250 15))
            (g-zero (create-evolution-wire-guard 0 0 0)))
        ;; Verify exact constructor clamping `fxmax 1 ...` (kills fxmin mutations on L108-L110)
        (check (evolution-wire-guard-base-ms g-def) => 15)
        (check (evolution-wire-guard-cap-ms g-def) => 250)
        (check (evolution-wire-guard-grace-ms g-def) => 15)
        (check (evolution-wire-guard-base-ms g-zero) => 1)
        (check (evolution-wire-guard-cap-ms g-zero) => 1)
        (check (evolution-wire-guard-grace-ms g-zero) => 1)
        (check (wire-guard-stopped? g) => #f)
        ;; Active tiny 1ms backoff completes cleanly with #t
        (check (wire-guard-wait-backoff! g 0) => #t)
        ;; Stop returns #t first time, #f second time
        (check (wire-guard-stop! g) => #t)
        (check (wire-guard-stop! g) => #f)
        (check (wire-guard-stopped? g) => #t)
        ;; Wait after stop fails closed with #f
        (check (wire-guard-wait-backoff! g 0) => #f)
        (let ((st (wire-guard-stats g)))
          (check (cdr (assq 'stopped? st)) => #t)
          (check (cdr (assq 'backoff-waits st)) => 1)
          (check (cdr (assq 'sleep-calls st)) => 0)
          (check (cdr (assq 'condvars st)) => 0))))

    (test-case "wire-guard-schedule-disconnect! deduplicates per-DID storms, cleans up faults, and fences after stop"
      (reset-wire-guard-objects-fault-count!)
      (let* ((g (create-evolution-wire-guard 2 10 2))
             (gate (create-event-latch 'disc-gate))
             (done-a (create-event-latch 'disc-done-a))
             (done-b (create-event-latch 'disc-done-b))
             (runs-a (make-atomic-fxbox 0)))
        ;; Claim DID A once; second & third concurrent calls for DID A coalesce!
        (let* ((ok1 (wire-guard-schedule-disconnect!
                      g "did:peer:a"
                      (lambda ()
                        (event-latch-wait-timeout! gate 0.2)
                        (atomic-fxbox-fetch-add! runs-a 1 (memory-order release))
                        (event-latch-signal! done-a))))
               (ok2 (wire-guard-schedule-disconnect! g "did:peer:a" (lambda () (void))))
               (ok3 (wire-guard-schedule-disconnect! g "did:peer:a" (lambda () (void))))
               ;; Distinct DID B is admitted concurrently and throws an error (must still release!)
               (okb (wire-guard-schedule-disconnect!
                      g "did:peer:b"
                      (lambda ()
                        (event-latch-wait-timeout! gate 0.2)
                        (event-latch-signal! done-b)
                        (error "injected-disconnect-fault")))))
          (check ok1 => #t)
          (check ok2 => #f)
          (check ok3 => #f)
          (check okb => #t)
          (check (wire-guard-coalesced-disconnects g) => 2)
          (check (fx<= (wire-guard-active-disconnectors g) 2) => #t)
          ;; Release gate and wait for both workers to finish and decrement active-disconnectors to 0
          (event-latch-signal! gate)
          (event-latch-wait-timeout! done-a 1.0)
          (event-latch-wait-timeout! done-b 1.0)
          (let ((drain-latch (create-event-latch 'drain)))
            (event-latch-wait-predicate! drain-latch (lambda () (fx= (wire-guard-active-disconnectors g) 0)) 0.5))
          (check (atomic-fxbox-ref runs-a (memory-order acquire)) => 1)
          (check (wire-guard-active-disconnectors g) => 0)
          (check (fx>= (wire-guard-objects-fault-count) 1) => #t))
        ;; After stop, schedule-disconnect! rejects immediately
        (wire-guard-stop! g)
        (check (wire-guard-schedule-disconnect! g "did:peer:c" (lambda () (void))) => #f)))

    (test-case "EventDrivenWireGuardPolicy and EnableEventDrivenWireGuard POO mixin expose zero-sleep contract"
      (let* ((base (.o (node-id := 'evo-test)))
             (ext  (EnableEventDrivenWireGuard base))
             (exp  (.@ ext event-driven-wire-guard))
             (pol  (.@ exp policy)))
        (check (.@ pol zero-thread-sleep?) => #t)
        (check (.@ pol zero-condvar?) => #t)
        (check (.@ pol zero-waiter-leak?) => #t)
        (check (.@ pol backoff-base-ms) => 15)
        (check (.@ pol backoff-cap-ms) => 250)
        (check (.@ exp feature) => 'evolution-event-driven-wire-guard)))))
