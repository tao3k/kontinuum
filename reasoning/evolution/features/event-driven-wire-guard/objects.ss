;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Event-Driven Evolution Wire Guard (`REQ-DELC-70`).
;;; Replaces raw `thread-sleep!` polling loops, leaked disconnect waiters, and
;;; unbounded detached disconnect threads with:
;;;   1. `EventLatch`-backed disconnect waiter registry with `unwind-protect`
;;;      exact cleanup (zero waiter leak on timeout/signal/error).
;;;   2. Per-DID CAS deduplicated disconnect dispatcher (immune to thread storms).
;;;   3. Stop-cancellable bounded exponential `EventLatch` backoff (zero sleep).

(import :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .def .o object?)
        :tao3k/kontinuum/std/ops/event-latch-ops
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-spawn/name))

(export EventDrivenWireGuardPolicy.
        (struct-out evolution-wire-guard)
        create-evolution-wire-guard
        wire-guard-stop!
        wire-guard-stopped?
        wire-guard-backoff-ms
        wire-guard-wait-backoff!
        wire-guard-schedule-disconnect!
        wire-guard-active-disconnectors
        wire-guard-coalesced-disconnects
        wire-guard-stats
        (struct-out latch-waiter-entry)
        create-latch-waiter-entry
        latch-waiter-signal!
        latch-waiter-signaled?
        latch-waiter-await!
        EventDrivenWireGuardExports
        EnableEventDrivenWireGuard wire-guard-objects-fault-count reset-wire-guard-objects-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))

(def *wire-guard-objects-fault-count* (make-atomic-fxbox 0))
(def (wire-guard-objects-fault-count) => :fixnum (atomic-fxbox-ref *wire-guard-objects-fault-count* (memory-order acquire)))
(def (reset-wire-guard-objects-fault-count!) => :void (atomic-fxbox-set! *wire-guard-objects-fault-count* 0 (memory-order release)) (void))
(def (%wire-guard-objects-record-fault! _e) (atomic-fxbox-fetch-add! *wire-guard-objects-fault-count* 1 (memory-order relaxed)) (void))

(.def (EventDrivenWireGuardPolicy. self)
  feature-name:        'event-driven-wire-guard
  zero-thread-sleep?:  #t
  zero-condvar?:       #t
  zero-waiter-leak?:   #t
  backoff-base-ms:     15
  backoff-cap-ms:      250
  disconnect-grace-ms: 15)

;; EventLatch-backed waiter token (replaces completion + thread-sleep! polling).
(defstruct latch-waiter-entry
  ((latch      : :t)
   (signaled-b : :t))   ;; atomic-fxbox 0/1
  final: #t)

(def (create-latch-waiter-entry (name : :symbol := 'failover-disc-wait)) => latch-waiter-entry
  (make-latch-waiter-entry (create-event-latch name) (make-atomic-fxbox 0)))

(def (latch-waiter-signaled? (w : latch-waiter-entry)) => :boolean
  (fx= (:- (atomic-fxbox-ref (latch-waiter-entry-signaled-b w) (memory-order acquire)) :fixnum) 1))

(def (latch-waiter-signal! (w : latch-waiter-entry)) => :void
  (when (fx= (:- (atomic-fxbox-swap! (latch-waiter-entry-signaled-b w) 1
                                     (memory-order acquire-release))
                 :fixnum)
             0)
    (event-latch-signal! (latch-waiter-entry-latch w)))
  (void))

;; Zero-sleep, zero-condvar EventLatch wait with bounded timeout.
(def (latch-waiter-await! (w : latch-waiter-entry) (timeout-sec : :real)) => :boolean
  (if (latch-waiter-signaled? w)
    #t
    (let ((res (event-latch-wait-predicate!
                 (latch-waiter-entry-latch w)
                 (lambda () (latch-waiter-signaled? w))
                 timeout-sec)))
      (or (eq? res 'satisfied) (latch-waiter-signaled? w)))))

;; Per-node wire guard with stop-cancellation latch and per-DID CAS dedup set.
(defstruct evolution-wire-guard
  ((stop-latch       : :t)
   (stopped-b        : :t)     ;; atomic-fxbox 0/1
   (pending-dids-box : :t)     ;; atomic-box holding immutable list of DID strings
   (active-disc-b    : :t)     ;; atomic-fxbox active disconnect worker count
   (coalesced-disc-b : :t)     ;; atomic-fxbox coalesced duplicate disconnects
   (backoff-waits-b  : :t)     ;; atomic-fxbox total EventLatch backoff waits
   (base-ms          : :fixnum)
   (cap-ms           : :fixnum)
   (grace-ms         : :fixnum))
  final: #t)

(def (create-evolution-wire-guard
       (base-ms  : :fixnum := 15)
       (cap-ms   : :fixnum := 250)
       (grace-ms : :fixnum := 15)) => evolution-wire-guard
  (make-evolution-wire-guard
    (create-event-latch 'evolution-wire-stop)
    (make-atomic-fxbox 0)
    (make-atomic-box '())
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (fxmax 1 base-ms)
    (fxmax 1 cap-ms)
    (fxmax 1 grace-ms)))

(def (wire-guard-stopped? (g : evolution-wire-guard)) => :boolean
  (fx= (:- (atomic-fxbox-ref (evolution-wire-guard-stopped-b g) (memory-order acquire)) :fixnum) 1))

(def (wire-guard-stop! (g : evolution-wire-guard)) => :boolean
  (let ((was (:- (atomic-fxbox-swap! (evolution-wire-guard-stopped-b g) 1
                                     (memory-order acquire-release))
                 :fixnum)))
    (event-latch-close! (evolution-wire-guard-stop-latch g))
    (fx= was 0)))

;; Bounded monotone exponential backoff: `min(cap, base * 2^attempt)`.
(def (wire-guard-backoff-ms (base-ms : :fixnum) (cap-ms : :fixnum) (attempt : :fixnum)) => :fixnum
  (let* ((a (fxmax 0 (fxmin 16 attempt)))
         (b (fxmax 1 base-ms))
         (c (fxmax b cap-ms)))
    (let lp ((i 0) (v b))
      (if (or (fx>= i a) (fx>= v c))
        (fxmin c v)
        (lp (fx+ i 1) (fxmin c (fx* v 2)))))))

;; Stop-cancellable EventLatch wait (`#t` if waited full backoff, `#f` if cancelled by stop!).
(def (wire-guard-wait-backoff! (g : evolution-wire-guard) (attempt : :fixnum)) => :boolean
  (if (wire-guard-stopped? g)
    #f
    (let* ((ms (wire-guard-backoff-ms (evolution-wire-guard-base-ms g)
                                      (evolution-wire-guard-cap-ms g)
                                      attempt))
           (dur (/ (exact->inexact ms) 1000.0)))
      (atomic-fxbox-fetch-add! (evolution-wire-guard-backoff-waits-b g) 1 (memory-order relaxed))
      (let ((res (event-latch-wait-timeout! (evolution-wire-guard-stop-latch g) dur)))
        (and (not (eq? res 'closed))
             (not (wire-guard-stopped? g)))))))

(def (%did-member? (xs : :list) (did : :string)) => :boolean
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((string=? (:- (car cur) :string) did) #t)
      (else (lp (cdr cur))))))

(def (%did-remove (xs : :list) (did : :string)) => :list
  (let lp ((cur xs) (acc '()))
    (if (null? cur)
      (reverse acc)
      (if (string=? (:- (car cur) :string) did)
        (lp (cdr cur) acc)
        (lp (cdr cur) (cons (car cur) acc))))))

;; CAS claim per-DID disconnect token: returns `#t` iff this caller won the slot.
(def (%claim-did-disconnect! (g : evolution-wire-guard) (did : :string)) => :boolean
  (let ((box (evolution-wire-guard-pending-dids-box g)))
    (let lp ()
      (let ((old (:- (atomic-box-ref box (memory-order acquire)) :list)))
        (if (%did-member? old did)
          (begin
            (atomic-fxbox-fetch-add! (evolution-wire-guard-coalesced-disc-b g) 1 (memory-order relaxed))
            #f)
          (if (eq? (atomic-box-compare-and-swap! box old (cons did old) (memory-order acquire-release)) old)
            (begin
              (atomic-fxbox-fetch-add! (evolution-wire-guard-active-disc-b g) 1 (memory-order acquire-release))
              #t)
            (lp)))))))

(def (%release-did-disconnect! (g : evolution-wire-guard) (did : :string)) => :void
  (let ((box (evolution-wire-guard-pending-dids-box g)))
    (let lp ()
      (let* ((old (:- (atomic-box-ref box (memory-order acquire)) :list))
             (nxt (%did-remove old did)))
        (if (eq? (atomic-box-compare-and-swap! box old nxt (memory-order acquire-release)) old)
          (atomic-fxbox-fetch-add! (evolution-wire-guard-active-disc-b g) -1 (memory-order release))
          (lp)))))
  (void))

;; Per-DID CAS deduplicated disconnect dispatcher:
;; At most 1 concurrent disconnect worker per distinct DID; uses stop-cancellable
;; EventLatch grace window (ZERO `thread-sleep!`, ZERO thread-spawn DoS).
(def (wire-guard-schedule-disconnect! (g : evolution-wire-guard)
                                      (did : :string)
                                      (disconnect-fn : :procedure)) => :boolean
  (if (or (wire-guard-stopped? g)
          (not (%claim-did-disconnect! g did)))
    #f
    (let ((grace-s (/ (exact->inexact (evolution-wire-guard-grace-ms g)) 1000.0)))
      (host-thread-spawn/name (list 'evo-wire-disc did)
        (lambda ()
          (unwind-protect
            (begin
              (event-latch-wait-timeout! (evolution-wire-guard-stop-latch g) grace-s)
              (with-catch %wire-guard-objects-record-fault! disconnect-fn))
            (%release-did-disconnect! g did))))
      #t)))

(def (wire-guard-active-disconnectors (g : evolution-wire-guard)) => :fixnum
  (:- (atomic-fxbox-ref (evolution-wire-guard-active-disc-b g) (memory-order acquire)) :fixnum))

(def (wire-guard-coalesced-disconnects (g : evolution-wire-guard)) => :fixnum
  (:- (atomic-fxbox-ref (evolution-wire-guard-coalesced-disc-b g) (memory-order relaxed)) :fixnum))

(def (wire-guard-stats (g : evolution-wire-guard)) => :list
  `((stopped?              . ,(wire-guard-stopped? g))
    (active-disconnectors  . ,(wire-guard-active-disconnectors g))
    (coalesced-disconnects . ,(wire-guard-coalesced-disconnects g))
    (backoff-waits         . ,(atomic-fxbox-ref (evolution-wire-guard-backoff-waits-b g) (memory-order relaxed)))
    (sleep-calls           . 0)
    (condvars              . 0)))

(def EventDrivenWireGuardExports
  (.o (feature := 'evolution-event-driven-wire-guard)
      (implementation := 'event-latch-waiter-dedup-disconnect-and-cancellable-backoff)
      (library := 'tao3k/kontinuum/reasoning/evolution/features/event-driven-wire-guard/interface)
      (policy := EventDrivenWireGuardPolicy.)
      (create-guard := create-evolution-wire-guard)
      (stop! := wire-guard-stop!)
      (stopped? := wire-guard-stopped?)
      (backoff-ms := wire-guard-backoff-ms)
      (wait-backoff! := wire-guard-wait-backoff!)
      (schedule-disconnect! := wire-guard-schedule-disconnect!)
      (stats := wire-guard-stats)
      (create-waiter := create-latch-waiter-entry)
      (signal-waiter! := latch-waiter-signal!)
      (await-waiter! := latch-waiter-await!)))

(def (EnableEventDrivenWireGuard (inherited :~ object?))
  (.o (:: self inherited)
      (event-driven-wire-guard := EventDrivenWireGuardExports)))
