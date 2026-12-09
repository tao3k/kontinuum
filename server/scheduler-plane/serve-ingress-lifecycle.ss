;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.SchedulerPlane
;;; Feature:   ServeIngressLifecycle
;;;
;;; Native `:std/sync/atomic` & `:std/sync/mutex-guard` server ingress
;;; lifecycle, bounded FIFO ingress registry (eliminating unbounded global
;;; `eq-concurrent-table` leaks and custom `runtime/concurrency/atomic`
;;; counter wrappers), and fail-closed shutdown admission gate.
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO custom SMP wrappers, ZERO `Any`/`:t`.

(import :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/server/scheduler-plane/serve-record-defs)

(export +serve-ingress-default-max-entries+
        enqueue-request!
        drain-server-ingress!
        server-ingress-pending?
        server-ingress-sleeping?
        server-ingress-set-sleeping!
        server-ingress-stats
        server-ingress-detach!
        server-ingress-configure-max-entries!
        server-ingress-registry-size
        server-shutting-down?
        request-server-shutdown!
        reset-server-shutdown!
        server-ingress-telemetry-snapshot)

(def +serve-ingress-default-max-entries+ 64)

(defstruct %server-ingress
  ((merger       : two-queue-merger)
   (sleeping?    : AtomicFxBox)
   (wake-sent    : AtomicFxBox)
   (wake-skipped : AtomicFxBox)
   (rejected-sd  : AtomicFxBox))
  final: #t)

(def %server-shutting-down   (make-atomic-fxbox 0))
(def %server-shutdown-epoch  (make-atomic-fxbox 0))
(def %ingress-rejected-sd    (make-atomic-fxbox 0))
(def %ingress-evicted-total  (make-atomic-fxbox 0))
(def %ingress-max-entries    (make-atomic-fxbox +serve-ingress-default-max-entries+))

;; Bounded FIFO registry mapping `server-state` (eq? identity) -> `%server-ingress`.
;; Uses amortized-O(1) head/tail FIFO queue under native `:std/sync/mutex-guard`.
(def %ingress-reg-mu   (make-mutex 'serve-ingress-registry))
(def %ingress-reg-tbl  (make-table test: eq?))
(def %ingress-fifo-hd  '())
(def %ingress-fifo-tl  '())

(def (%fifo-push! key) => :void
  (set! %ingress-fifo-tl (cons key %ingress-fifo-tl))
  (void))

(def (%fifo-pop-live!)
  (let lp ()
    (when (and (null? %ingress-fifo-hd) (pair? %ingress-fifo-tl))
      (set! %ingress-fifo-hd (reverse %ingress-fifo-tl))
      (set! %ingress-fifo-tl '()))
    (if (null? %ingress-fifo-hd)
      #f
      (let ((k (car %ingress-fifo-hd)))
        (set! %ingress-fifo-hd (cdr %ingress-fifo-hd))
        (if (table-ref %ingress-reg-tbl k #f)
          k
          (lp))))))

(def (%evict-to-limit-locked! (cap : :fixnum)) => :void
  (let lp ()
    (when (fx> (table-length %ingress-reg-tbl) cap)
      (let ((oldest (%fifo-pop-live!)))
        (when oldest
          (table-set! %ingress-reg-tbl oldest)
          (atomic-fxbox-fetch-add! %ingress-evicted-total 1 (memory-order relaxed))
          (lp)))))
  (void))

(def (%lookup-server-ingress (st : server-state))
  (with-owned-mutex-wait %ingress-reg-mu
    (table-ref %ingress-reg-tbl st #f)))

(def (%get-server-ingress (st : server-state)) => %server-ingress
  (:- (with-owned-mutex-wait %ingress-reg-mu
        (let ((existing (table-ref %ingress-reg-tbl st #f)))
          (if (%server-ingress? existing)
            existing
            (let* ((cap (fxmax 1 (atomic-fxbox-ref %ingress-max-entries (memory-order acquire))))
                   (fresh (make-%server-ingress (new-two-queue-merger)
                                                (make-atomic-fxbox 0)
                                                (make-atomic-fxbox 0)
                                                (make-atomic-fxbox 0)
                                                (make-atomic-fxbox 0))))
              (when (fx>= (table-length %ingress-reg-tbl) cap)
                (%evict-to-limit-locked! (fx- cap 1)))
              (table-set! %ingress-reg-tbl st fresh)
              (%fifo-push! st)
              fresh))))
      %server-ingress))

(def (server-ingress-configure-max-entries! (max-entries : :fixnum)) => :fixnum
  (let ((clamped (fxmax 1 max-entries)))
    (atomic-fxbox-set! %ingress-max-entries clamped (memory-order release))
    (with-owned-mutex-wait %ingress-reg-mu
      (%evict-to-limit-locked! clamped))
    clamped))

(def (server-ingress-registry-size) => :fixnum
  (:- (with-owned-mutex-wait %ingress-reg-mu
        (table-length %ingress-reg-tbl))
      :fixnum))

(def (server-ingress-detach! (st : server-state)) => :boolean
  (and (with-owned-mutex-wait %ingress-reg-mu
         (if (table-ref %ingress-reg-tbl st #f)
           (begin
             (table-set! %ingress-reg-tbl st)
             #t)
           #f))
       #t))

(def (server-shutting-down?) => :boolean
  (fx> (atomic-fxbox-ref %server-shutting-down (memory-order acquire)) 0))

(def (reset-server-shutdown!) => :void
  (atomic-fxbox-set! %server-shutting-down 0 (memory-order release))
  (void))

(def (request-server-shutdown! (st : server-state)) => :void
  (using (s st :- server-state)
    (when (fx= (atomic-fxbox-compare-and-swap! %server-shutting-down 0 1
                                               (memory-order sequentially-consistent))
               0)
      (atomic-fxbox-fetch-add! %server-shutdown-epoch 1 (memory-order relaxed))
      (with-owned-mutex-wait s.q-mutex
        (%cv-broadcast! s.q-cv))))
  (void))

(def (server-ingress-set-sleeping! (st : server-state) (sleeping? : :boolean)) => :void
  (using (ig (%get-server-ingress st) :- %server-ingress)
    (atomic-fxbox-set! ig.sleeping? (if sleeping? 1 0) (memory-order sequentially-consistent)))
  (void))

(def (server-ingress-sleeping? (st : server-state)) => :boolean
  (let ((raw (%lookup-server-ingress st)))
    (and (%server-ingress? raw)
         (fx= (atomic-fxbox-ref (%server-ingress-sleeping? (:- raw %server-ingress))
                                (memory-order sequentially-consistent))
              1))))

(def (server-ingress-pending? (st : server-state)) => :boolean
  (let ((raw (%lookup-server-ingress st)))
    (and (%server-ingress? raw)
         (not (two-queue-empty? (%server-ingress-merger (:- raw %server-ingress)))))))

;; Single-owner batch drain called by `scheduler-loop!` under `s.q-mutex`.
;; Moves currently enqueued lock-free `LFQueue` items into `s.pending-reqs`.
(def (drain-server-ingress! (st : server-state) (max-items : :fixnum := 0)) => :fixnum
  (let ((raw (%lookup-server-ingress st))
        (clamped-max (if (fx< max-items 0) 0 max-items)))
    (if (not (%server-ingress? raw))
      0
      (let ((batch (two-queue-drain-batch!
                     (%server-ingress-merger (:- raw %server-ingress))
                     clamped-max)))
        (if (null? batch)
          0
          (using (s st :- server-state)
            (set! s.pending-reqs
                  (if (null? s.pending-reqs)
                    batch
                    (append s.pending-reqs batch)))
            (length batch)))))))

(def (server-ingress-stats (st : server-state)) => :list
  (let ((raw (%lookup-server-ingress st)))
    (if (not (%server-ingress? raw))
      '()
      (using (ig (:- raw %server-ingress) :- %server-ingress)
        (append (two-queue-stats ig.merger)
                `((wake_signals . ,(atomic-fxbox-ref ig.wake-sent (memory-order acquire)))
                  (wake_skipped_active . ,(atomic-fxbox-ref ig.wake-skipped (memory-order acquire)))
                  (rejected_shutdown . ,(atomic-fxbox-ref ig.rejected-sd (memory-order acquire)))))))))

(def (server-ingress-telemetry-snapshot) => :list
  `((shutting-down . ,(server-shutting-down?))
    (shutdown-epoch . ,(atomic-fxbox-ref %server-shutdown-epoch (memory-order acquire)))
    (registry-size . ,(server-ingress-registry-size))
    (registry-limit . ,(atomic-fxbox-ref %ingress-max-entries (memory-order acquire)))
    (registry-evicted . ,(atomic-fxbox-ref %ingress-evicted-total (memory-order acquire)))
    (rejected-shutdown . ,(atomic-fxbox-ref %ingress-rejected-sd (memory-order acquire)))))

;; Fail-closed shutdown gate: rejects late enqueues once shutdown is active
;; without mutating the ingress queue or inflating `s.queued-reqs`.
(def (enqueue-request! (st : server-state) (req : gen-req) (lane : :symbol := 'peer))
  => :void
  (using (s st :- server-state)
    (using (ig (%get-server-ingress st) :- %server-ingress)
      (if (server-shutting-down?)
        (begin
          (atomic-fxbox-fetch-add! ig.rejected-sd 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! %ingress-rejected-sd 1 (memory-order relaxed))
          (void))
        (begin
          (two-queue-enqueue! ig.merger lane req)
          (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order sequentially-consistent))
          (if (fx= (atomic-fxbox-ref ig.sleeping? (memory-order sequentially-consistent)) 1)
            (begin
              (atomic-fxbox-fetch-add! ig.wake-sent 1 (memory-order relaxed))
              (with-owned-mutex-wait s.q-mutex
                (%cv-signal! s.q-cv)))
            (atomic-fxbox-fetch-add! ig.wake-skipped 1 (memory-order relaxed)))
          (void))))))
