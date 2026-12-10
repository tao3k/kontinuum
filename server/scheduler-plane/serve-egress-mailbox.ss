;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.SchedulerPlane
;;; Feature:   ServeEgressMailbox
;;;
;;; Native `:std/sync/atomic` & `:std/sync/mutex-guard` lock-free egress
;;; mailbox for per-request and multi-choice fan-out streams:
;;; - Multi-waiter sequentially-consistent atomic waiter counter with
;;;   `with-unwind-protect` decrement (eliminates binary sleep-flag lost wakes).
;;; - Three-state atomic close gate (0=open, 1=closing, 2=closed) with
;;;   exact-once 0->1 CAS and post-close push rejection.
;;; - Per-request exact-once 0->1 CAS resource-reclaim ownership fence
;;;   co-located on the lazy stream record (zero global table leak).
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO custom SMP wrappers, ZERO `Any`/`:t`.

(import :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/server/scheduler-plane/serve-record-defs)

(export fanout-push-event!
        fanout-pop-event-timeout!
        req-push-event!
        req-pop-event!
        req-pop-event-timeout!
        req-egress-stats
        req-egress-closed?
        req-egress-waiter-count
        req-egress-dropped-after-close
        req-cancel!
        req-cancelled-now?
        req-try-claim-reclaim!
        req-reclaimed?
        req-egress-telemetry-snapshot)

;; Three-state atomic close word:
;;   0 = open
;;   1 = closing (exact-once terminal 'done won CAS and is being enqueued)
;;   2 = closed  (terminal 'done published into LFQueue; consumers may drain to #f)
(defstruct %ev-stream
  (q
   (closed-b            : AtomicFxBox)
   (waiters             : AtomicFxBox)
   (reclaim-claimed     : AtomicFxBox)
   (dropped-after-close : AtomicFxBox)
   (active-pushes       : AtomicFxBox))
  final: #t)

(def %egress-enqueued      (make-atomic-fxbox 0))
(def %egress-wake-sent     (make-atomic-fxbox 0))
(def %egress-wake-skip     (make-atomic-fxbox 0))
(def %egress-dropped-late  (make-atomic-fxbox 0))
(def %egress-closed-total  (make-atomic-fxbox 0))
(def %egress-reclaim-wins  (make-atomic-fxbox 0))
(def %egress-reclaim-dups  (make-atomic-fxbox 0))

(def (%new-ev-stream) => %ev-stream
  (make-%ev-stream (new-lf-queue)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)))

(def (%ensure-req-ev-stream! (r : gen-req)) => %ev-stream
  (let ((q r.ev-queue))
    (if (and (pair? q) (%ev-stream? (car q)))
      (:- (car q) %ev-stream)
      (:- (with-owned-mutex-wait r.ev-mutex
            (let ((q2 r.ev-queue))
              (if (and (pair? q2) (%ev-stream? (car q2)))
                (car q2)
                (let ((fresh (%new-ev-stream)))
                  (set! r.ev-queue (list fresh))
                  fresh))))
          %ev-stream))))

(def (%ensure-fanout-ev-stream! (g : fanout-group)) => %ev-stream
  (let ((q g.mux-queue))
    (if (and (pair? q) (%ev-stream? (car q)))
      (:- (car q) %ev-stream)
      (:- (with-owned-mutex-wait g.mux-mu
            (let ((q2 g.mux-queue))
              (if (and (pair? q2) (%ev-stream? (car q2)))
                (car q2)
                (let ((fresh (%new-ev-stream)))
                  (set! g.mux-queue (list fresh))
                  fresh))))
          %ev-stream))))

(def (%ev-stream-notify-waiters! (st : %ev-stream) (mu : :mutex) (cv : :condvar)) => :void
  (if (fx> (atomic-fxbox-ref st.waiters (memory-order sequentially-consistent)) 0)
    (begin
      (atomic-fxbox-fetch-add! %egress-wake-sent 1 (memory-order relaxed))
      (with-owned-mutex-wait mu
        (%cv-broadcast! cv)))
    (atomic-fxbox-fetch-add! %egress-wake-skip 1 (memory-order relaxed)))
  (void))

;; RT-133: Linearizable Dekker 2-phase close protocol via `active-pushes`.
;; Guarantees ZERO non-terminal ghost items enqueued after terminal `'done`
;; and unwind-safe `closing (1) -> closed (2)` completion so consumers never deadlock.
;; Returns #t if enqueued, #f if rejected because the stream is already closing/closed.
(def (%ev-stream-push! (st : %ev-stream) (mu : :mutex) (cv : :condvar)
                       item (close? : :boolean))
  => :boolean
  (if close?
    (if (fx= (atomic-fxbox-compare-and-swap! st.closed-b 0 1 (memory-order sequentially-consistent)) 0)
      (unwind-protect
        (begin
          (let drain-lp ()
            (when (fx> (atomic-fxbox-ref st.active-pushes (memory-order sequentially-consistent)) 0)
              (thread-yield!)
              (drain-lp)))
          (lfq-enqueue! st.q item)
          (atomic-fxbox-fetch-add! %egress-enqueued 1 (memory-order sequentially-consistent))
          (atomic-fxbox-fetch-add! %egress-closed-total 1 (memory-order relaxed))
          #t)
        (begin
          (atomic-fxbox-set! st.closed-b 2 (memory-order sequentially-consistent))
          (%ev-stream-notify-waiters! st mu cv)))
      (begin
        (atomic-fxbox-fetch-add! st.dropped-after-close 1 (memory-order relaxed))
        (atomic-fxbox-fetch-add! %egress-dropped-late 1 (memory-order relaxed))
        #f))
    (begin
      (atomic-fxbox-fetch-add! st.active-pushes 1 (memory-order sequentially-consistent))
      (unwind-protect
        (if (fx> (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 0)
          (begin
            (atomic-fxbox-fetch-add! st.dropped-after-close 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! %egress-dropped-late 1 (memory-order relaxed))
            #f)
          (begin
            (lfq-enqueue! st.q item)
            (atomic-fxbox-fetch-add! %egress-enqueued 1 (memory-order sequentially-consistent))
            (%ev-stream-notify-waiters! st mu cv)
            #t))
        (atomic-fxbox-fetch-add! st.active-pushes -1 (memory-order sequentially-consistent))))))

(def (req-egress-stats) => :list
  `((events_enqueued . ,(atomic-fxbox-ref %egress-enqueued (memory-order acquire)))
    (wake_signals . ,(atomic-fxbox-ref %egress-wake-sent (memory-order acquire)))
    (wake_skipped_active . ,(atomic-fxbox-ref %egress-wake-skip (memory-order acquire)))
    (dropped_after_close . ,(atomic-fxbox-ref %egress-dropped-late (memory-order acquire)))
    (streams_closed . ,(atomic-fxbox-ref %egress-closed-total (memory-order acquire)))))

(def (req-egress-telemetry-snapshot) => :list
  `((events-enqueued . ,(atomic-fxbox-ref %egress-enqueued (memory-order acquire)))
    (wake-signals . ,(atomic-fxbox-ref %egress-wake-sent (memory-order acquire)))
    (wake-skipped-active . ,(atomic-fxbox-ref %egress-wake-skip (memory-order acquire)))
    (dropped-after-close . ,(atomic-fxbox-ref %egress-dropped-late (memory-order acquire)))
    (streams-closed . ,(atomic-fxbox-ref %egress-closed-total (memory-order acquire)))
    (reclaim-winners . ,(atomic-fxbox-ref %egress-reclaim-wins (memory-order acquire)))
    (reclaim-duplicates . ,(atomic-fxbox-ref %egress-reclaim-dups (memory-order acquire)))))

(def (req-egress-closed? (req : gen-req)) => :boolean
  (using (r req :- gen-req)
    (let ((q r.ev-queue))
      (if (and (pair? q) (%ev-stream? (car q)))
        (fx> (atomic-fxbox-ref (%ev-stream-closed-b (:- (car q) %ev-stream))
                               (memory-order acquire))
             0)
        r.ev-closed?))))

(def (req-egress-waiter-count (req : gen-req)) => :fixnum
  (using (r req :- gen-req)
    (let ((q r.ev-queue))
      (if (and (pair? q) (%ev-stream? (car q)))
        (atomic-fxbox-ref (%ev-stream-waiters (:- (car q) %ev-stream))
                          (memory-order acquire))
        0))))

(def (req-egress-dropped-after-close (req : gen-req)) => :fixnum
  (using (r req :- gen-req)
    (let ((q r.ev-queue))
      (if (and (pair? q) (%ev-stream? (car q)))
        (atomic-fxbox-ref (%ev-stream-dropped-after-close (:- (car q) %ev-stream))
                          (memory-order acquire))
        0))))

(def (fanout-push-event! (fg : fanout-group) (choice-idx : :fixnum) (ev : :pair)) => :void
  (using (g fg :- fanout-group)
    (%ev-stream-push! (%ensure-fanout-ev-stream! g) g.mux-mu g.mux-cv
                      (cons choice-idx ev) #f)
    (void)))

(def (fanout-pop-event-timeout! (fg : fanout-group) (timeout-s : :flonum)) => :pair
  (using (g fg :- fanout-group)
    (using (st (%ensure-fanout-ev-stream! g) :- %ev-stream)
      (let-values (((ok? item) (lfq-try-dequeue! st.q)))
        (if ok?
          (:- item :pair)
          (:- (with-owned-mutex-wait g.mux-mu
                (atomic-fxbox-fetch-add! st.waiters 1 (memory-order sequentially-consistent))
                (with-unwind-protect
                  (lambda ()
                    (let-values (((ok2? it2) (lfq-try-dequeue! st.q)))
                      (if ok2?
                        it2
                        (begin
                          (%cv-wait-relock! g.mux-mu g.mux-cv timeout-s)
                          (let-values (((ok3? it3) (lfq-try-dequeue! st.q)))
                            (if ok3? it3 (cons -1 (cons 'timeout #f))))))))
                  (lambda ()
                    (atomic-fxbox-fetch-add! st.waiters -1 (memory-order sequentially-consistent)))))
              :pair))))))

(def (req-push-event! (req : gen-req) (ev : :pair)) => :void
  (using (r req :- gen-req)
    (let ((fg r.fanout))
      (if fg
        (fanout-push-event! fg r.choice-index ev)
        (let* ((done? (eq? (car ev) 'done))
               (st (%ensure-req-ev-stream! r)))
          (when (%ev-stream-push! st r.ev-mutex r.ev-cv ev done?)
            (when done?
              (set! r.ev-closed? #t)))
          (void))))))

(def (%ev-closed-drain (st : %ev-stream)) => (Maybe :pair)
  (let-values (((ok? ev) (lfq-try-dequeue! st.q)))
    (if ok? (:- ev :pair) #f)))

(def (req-pop-event! (req : gen-req)) => (Maybe :pair)
  (using (r req :- gen-req)
    (using (st (%ensure-req-ev-stream! r) :- %ev-stream)
      (let loop () => (Maybe :pair)
        (let-values (((ok? ev) (lfq-try-dequeue! st.q)))
          (cond
           (ok? (:- ev :pair))
           ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 2)
            (%ev-closed-drain st))
           (else
            (let ((res
                   (with-owned-mutex-wait r.ev-mutex
                     (atomic-fxbox-fetch-add! st.waiters 1 (memory-order sequentially-consistent))
                     (with-unwind-protect
                       (lambda ()
                         (let-values (((ok2? ev2) (lfq-try-dequeue! st.q)))
                           (cond
                            (ok2? (cons 'item ev2))
                            ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 2)
                             (cons 'closed (%ev-closed-drain st)))
                            (else
                             (%cv-wait-relock! r.ev-mutex r.ev-cv)
                             'retry))))
                       (lambda ()
                         (atomic-fxbox-fetch-add! st.waiters -1 (memory-order sequentially-consistent)))))))
              (cond
               ((eq? res 'retry) (loop))
               ((and (pair? res) (eq? (car res) 'item)) (:- (cdr res) :pair))
               ((and (pair? res) (eq? (car res) 'closed))
                (let ((tail (cdr res)))
                  (if (pair? tail) (:- tail :pair) #f)))
               (else #f))))))))))

(def (req-pop-event-timeout! (req : gen-req) (timeout-s : :flonum)) => (Maybe :pair)
  (using (r req :- gen-req)
    (using (st (%ensure-req-ev-stream! r) :- %ev-stream)
      (let-values (((ok? ev) (lfq-try-dequeue! st.q)))
        (cond
         (ok? (:- ev :pair))
         ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 2)
          (%ev-closed-drain st))
         (else
          (let ((res
                 (with-owned-mutex-wait r.ev-mutex
                   (atomic-fxbox-fetch-add! st.waiters 1 (memory-order sequentially-consistent))
                   (with-unwind-protect
                     (lambda ()
                       (let-values (((ok2? ev2) (lfq-try-dequeue! st.q)))
                         (cond
                          (ok2? ev2)
                          ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 2)
                           (%ev-closed-drain st))
                          (else
                           (%cv-wait-relock! r.ev-mutex r.ev-cv timeout-s)
                           (let-values (((ok3? ev3) (lfq-try-dequeue! st.q)))
                             (cond
                              (ok3? ev3)
                              ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 2)
                               (%ev-closed-drain st))
                              (else (cons 'timeout #f))))))))
                     (lambda ()
                       (atomic-fxbox-fetch-add! st.waiters -1 (memory-order sequentially-consistent)))))))
            (if (pair? res) (:- res :pair) #f))))))))

(def (req-cancel! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (atomic-fxbox-set! r.cancelled? 1 (memory-order release))
    (void)))

(def (req-cancelled-now? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (fx> (atomic-fxbox-ref r.cancelled? (memory-order acquire)) 0)))

;; Exact-once atomic CAS ownership claim for `reclaim-req-resources!`.
;; Returns #t for the single winning actor and #f for all duplicate/concurrent callers.
(def (req-try-claim-reclaim! (req : gen-req)) => :boolean
  (using (r req :- gen-req)
    (using (st (%ensure-req-ev-stream! r) :- %ev-stream)
      (if (fx= (atomic-fxbox-compare-and-swap! st.reclaim-claimed 0 1
                                               (memory-order sequentially-consistent))
               0)
        (begin
          (atomic-fxbox-fetch-add! %egress-reclaim-wins 1 (memory-order relaxed))
          #t)
        (begin
          (atomic-fxbox-fetch-add! %egress-reclaim-dups 1 (memory-order relaxed))
          #f)))))

(def (req-reclaimed? (req : gen-req)) => :boolean
  (using (r req :- gen-req)
    (let ((q r.ev-queue))
      (and (pair? q)
           (%ev-stream? (car q))
           (fx= (atomic-fxbox-ref (%ev-stream-reclaim-claimed (:- (car q) %ev-stream))
                                  (memory-order acquire))
                1)))))
