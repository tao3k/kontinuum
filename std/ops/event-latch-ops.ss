;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Lock-Free Completion-Chain `EventLatch` (`std/ops/event-latch-ops.ss`).
;;;
;;; Canonical SSOT for zero-mutex, zero-condvar, zero-`thread-sleep!` native
;;; Gerbil-Actor Completion-Chain `EventLatch` (`REQ-DELC-61`):
;;;   - ZERO `make-mutex`, ZERO `make-condition-variable`, ZERO `thread-sleep!`.
;;;   - Capture-before-check zero-lost-wakeup protocol formally proven in
;;;     `EventLatchAndDispatchSafety.lean` and
;;;     `ReasoningClosureAndMopCapabilitiesSafety.lean` (Theorem 5).
;;;   - Promoted to Tier-1 `std/ops` so `std/`, `compiler/`, `profiles/`,
;;;     `kernel/`, `reasoning/`, `runtime/`, and `server/` share one canonical
;;;     implementation with zero upward imports.
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .def .mix .o force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  (struct-out event-latch)
  EventLatchFeatureContract
  create-event-latch
  event-latch-epoch
  event-latch-closed?
  event-latch-stats
  event-latch-signal!
  event-latch-close!
  event-latch-wait-since!
  event-latch-wait-predicate!
  event-latch-wait-timeout!
  ;; Tracked CLOS-MOP & `:clan/poo` Coordinator Prototype
  latch-notify!
  latch-shutdown!
  latch-await-epoch!
  EventLatchCoordinator.
  EnableEventLatch)

(declare (block) (standard-bindings) (extended-bindings))

;; Lock-free monotonic epoch + atomic completion-swap latch.
;; Waiters capture `comp-box` BEFORE observing `closed-box` & `epoch-box`,
;; guaranteeing zero lost wakeups across arbitrary fan-out interleavings without
;; a single mutex, condvar, or `(thread-sleep! ...)`.
(defstruct event-latch
  ((name        : :symbol)
   (epoch-box   : :t)     ;; `atomic-fxbox` monotonic signal generation
   (closed-box  : :t)     ;; `atomic-fxbox` 0 = open, 1 = closed
   (comp-box    : :t)     ;; `atomic-box` holding current pending `:std/sync/completion`
   (signals-box : :t)     ;; `atomic-fxbox` total signal count
   (wakeups-box : :t))    ;; `atomic-fxbox` total waiter wakeups
  final: #t)

(def EventLatchFeatureContract
  (make-feature-scope-contract
    'concurrency/event-latch-feature
    'event-latch
    'event-latch
    'zero-sleep-lockfree-completion-event-latch
    required-export-slot: 'coordinator))

(def %latch-timeout-sentinel '#(kont-event-latch-timeout))

(def (%now-s) => :flonum
  (:- (exact->inexact (host-clock-now-s)) :flonum))

(def (create-event-latch (name : :symbol := 'kont-event-latch)) => event-latch
  (make-event-latch
    name
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-box (make-completion name))
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (event-latch-epoch (latch : event-latch)) => :fixnum
  (atomic-fxbox-ref (event-latch-epoch-box latch) 'acquire))

(def (event-latch-closed? (latch : event-latch)) => :boolean
  (not (fx= (atomic-fxbox-ref (event-latch-closed-box latch) 'acquire) 0)))

(def (event-latch-stats (latch : event-latch)) => :list
  (list (cons 'name    (event-latch-name latch))
        (cons 'epoch   (event-latch-epoch latch))
        (cons 'closed? (event-latch-closed? latch))
        (cons 'signals (atomic-fxbox-ref (event-latch-signals-box latch) 'acquire))
        (cons 'wakeups (atomic-fxbox-ref (event-latch-wakeups-box latch) 'acquire))))

;; Lock-free broadcast wakeup:
;;   1. Increment `signals-box` BEFORE `epoch-box` with `acquire-release` so any
;;      observer seeing `epoch >= k` is guaranteed on ARM64 to observe `signals >= k`.
;;   2. Increment `epoch-box` with `acquire-release` so any waiter checking after
;;      this point immediately takes the fast path.
;;   3. Swap `comp-box` with a fresh completion and post the previous completion so
;;      every waiter that captured `old-comp` before step 2 wakes immediately.
(def (event-latch-signal! (latch : event-latch)) => :fixnum
  (atomic-fxbox-fetch-add! (event-latch-signals-box latch) 1 'acquire-release)
  (let* ((prev-ep (atomic-fxbox-fetch-add! (event-latch-epoch-box latch) 1 'acquire-release))
         (next-ep (fx+ prev-ep 1))
         (fresh   (make-completion (event-latch-name latch)))
         (old     (atomic-box-swap! (event-latch-comp-box latch) fresh 'acquire-release)))
    (completion-try-post! old 'signaled)
    next-ep))

;; Idempotent shutdown broadcast: sets `closed-box = 1`, bumps epoch, and posts
;; the current completion so ALL blocked waiters unblock immediately.
(def (event-latch-close! (latch : event-latch)) => :boolean
  (let ((was-open? (fx= (atomic-fxbox-compare-and-swap!
                          (event-latch-closed-box latch) 0 1 'acquire-release)
                        0)))
    (atomic-fxbox-fetch-add! (event-latch-epoch-box latch) 1 'acquire-release)
    (let* ((fresh (make-completion (event-latch-name latch)))
           (old   (atomic-box-swap! (event-latch-comp-box latch) fresh 'acquire-release)))
      (completion-try-post! old 'closed))
    was-open?))

;; Wait until `latch` advances strictly past `since-epoch`, closes, or optional
;; `timeout-sec` (`#f` = unbounded) expires. Returns `'signaled | 'closed | 'timeout`.
(def (event-latch-wait-since! (latch : event-latch)
                              (since-epoch : :fixnum)
                              (timeout-sec #f)) => :symbol
  (let ((deadline (and (real? timeout-sec)
                       (fl+ (%now-s) (flmax 0.0 (:- (exact->inexact timeout-sec) :flonum))))))
    (let lp ()
      ;; CRITICAL ORDERING (Zero Lost-Wakeup Proof):
      ;; Capture pending completion BEFORE reading `closed-box` and `epoch-box`.
      (let* ((comp   (atomic-box-ref (event-latch-comp-box latch) 'acquire))
             (closed (event-latch-closed? latch))
             (ep     (event-latch-epoch latch)))
        (cond
          (closed
           (atomic-fxbox-fetch-add! (event-latch-wakeups-box latch) 1 'acquire-release)
           'closed)
          ((fx> ep since-epoch)
           (atomic-fxbox-fetch-add! (event-latch-wakeups-box latch) 1 'acquire-release)
           'signaled)
          ((and deadline (fl>= (%now-s) deadline))
           'timeout)
          (else
           (let ((res (if deadline
                        (%completion-wait-deadline! comp deadline %latch-timeout-sentinel)
                        (completion-wait! comp))))
             (cond
               ((event-latch-closed? latch)
                (atomic-fxbox-fetch-add! (event-latch-wakeups-box latch) 1 'acquire-release)
                'closed)
               ((fx> (event-latch-epoch latch) since-epoch)
                (atomic-fxbox-fetch-add! (event-latch-wakeups-box latch) 1 'acquire-release)
                'signaled)
               ((eq? res %latch-timeout-sentinel)
                'timeout)
               (else (lp))))))))))

;; Event-driven predicate wait (`Zero thread-sleep!`):
;; Checks `(pred)` immediately; if false, awaits `latch` (bounded by optional
;; `quantum-sec` when waiting on an external async-signal/C flag that cannot
;; directly post `comp`, while still waking instantaneously on `event-latch-signal!`
;; or `event-latch-close!`).
;; Returns `#t` if `(pred)` became true, `#f` on timeout or latch close while false.
(def (event-latch-wait-predicate! (latch : event-latch)
                                  (pred : :procedure)
                                  (timeout-sec #f)
                                  (quantum-sec #f)) => :boolean
  (let ((deadline (and (real? timeout-sec)
                       (fl+ (%now-s) (flmax 0.0 (:- (exact->inexact timeout-sec) :flonum))))))
    (let lp ()
      (let ((ep (event-latch-epoch latch)))
        (cond
          ((pred) #t)
          ((event-latch-closed? latch) (and (pred) #t))
          ((and deadline (fl>= (%now-s) deadline)) (and (pred) #t))
          (else
           (let* ((rem (and deadline (flmax 0.0 (fl- deadline (%now-s)))))
                  (step-timeout
                   (cond
                     ((and rem (real? quantum-sec))
                      (flmin rem (flmax 0.001 (:- (exact->inexact quantum-sec) :flonum))))
                     (rem rem)
                     ((real? quantum-sec)
                      (flmax 0.001 (:- (exact->inexact quantum-sec) :flonum)))
                     (else #f))))
             (event-latch-wait-since! latch ep step-timeout)
             (lp))))))))

;; Interruptible timed wait on `latch` (replaces `(thread-sleep! dur)` cleanly so
;; shutdown or signal wakes the thread in microseconds).
(def (event-latch-wait-timeout! (latch : event-latch) (duration-sec : :real)) => :symbol
  (let ((ep (event-latch-epoch latch)))
    (event-latch-wait-since! latch ep duration-sec)))

;; ============================================================================
;; Tracked CLOS-MOP & `:clan/poo` Coordinator Prototype
;; ============================================================================

(.defgeneric latch-notify! (coord latch)
  (protocol +std-contract-protocol+))
(.defgeneric latch-shutdown! (coord latch)
  (protocol +std-contract-protocol+))
(.defgeneric latch-await-epoch! (coord latch since-epoch timeout-sec)
  (protocol +std-contract-protocol+))

(.def (EventLatchCoordinator. self [AlgorithmEngineBase.])
  feature-name:        'event-latch
  implementation-name: 'zero-sleep-lockfree-completion-event-latch
  zero-thread-sleep?:  #t
  zero-condvar?:       #t
  zero-mutex?:         #t)

(without-observation
  (lambda ()
    (.defmethod (latch-notify! (coord (prototype EventLatchCoordinator.)) latch)
      (event-latch-signal! latch))

    (.defmethod (latch-shutdown! (coord (prototype EventLatchCoordinator.)) latch)
      (event-latch-close! latch))

    (.defmethod (latch-await-epoch! (coord (prototype EventLatchCoordinator.)) latch since-epoch timeout-sec)
      (event-latch-wait-since! latch since-epoch timeout-sec))

    (.defmethod (engine-capabilities (eng (prototype EventLatchCoordinator.)))
      (qualifier policy-append)
      '(zero-thread-sleep-polling
        zero-condvar-lockfree-completion-chain
        zero-lost-wakeup-capture-before-check
        immediate-shutdown-broadcast))))

(def EnableEventLatch
  (.o coordinator:                 EventLatchCoordinator.
      (create-event-latch := create-event-latch)
      (event-latch-signal! := event-latch-signal!)
      (event-latch-close! := event-latch-close!)
      (event-latch-wait-since! := event-latch-wait-since!)
      (event-latch-wait-predicate! := event-latch-wait-predicate!)
      (event-latch-wait-timeout! := event-latch-wait-timeout!)))

(force-object EnableEventLatch)
