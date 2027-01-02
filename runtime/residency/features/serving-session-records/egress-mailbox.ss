;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.SchedulerPlane
;;; Feature:   ActorServingPlaneProtocol
;;;
;;; Zero-condvar, lock-free multi-waiter broadcast egress mailbox for
;;; per-request and multi-choice fan-out streams built directly on Gerbil-Actor's
;;; native `:std/sync/atomic` inline MOP `struct-atomic-*` slots (128-byte
;;; cache-line isolated) and 4-state lock-free `:std/sync/completion`
;;; (`%completion-wait-deadline!`):
;;; - Multi-waiter sequentially-consistent inline atomic waiter counter with
;;;   `with-unwind-protect` decrement and shared epoch `Completion` broadcast
;;;   (zero mutex acquisitions on push, pop, sleep, or wake; zero condvars).
;;; - Three-state inline atomic close gate (0=open, 1=closing, 2=closed) with
;;;   exact-once 0->1 CAS, Dekker `active-pushes` drain, and post-close reject.
;;; - Per-request exact-once 0->1 inline atomic CAS resource-reclaim ownership
;;;   fence co-located on `%ev-stream` (zero global table leak).
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO condition variables, ZERO `Any`/`:t`.

(import :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        ./records.ss
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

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

(def %egress-timeout-sentinel '#(kont-egress-timeout))

;; Three-state inline atomic close word:
;;   0 = open
;;   1 = closing (exact-once terminal 'done won CAS and is draining active-pushes)
;;   2 = closed  (terminal 'done published into LFQueue; consumers may drain to #f)
;; 128-byte cache-line isolation (16 pad slots) separates producer/close hot
;; words from consumer/waiter/wake-comp hot words on Apple Silicon M-series.
(defstruct %ev-stream
  (q
   (closed-b            :- :fixnum)
   (active-pushes       :- :fixnum)
   (dropped-after-close :- :fixnum)
   (reclaim-claimed     :- :fixnum)
   (_p01 : :fixnum) (_p02 : :fixnum) (_p03 : :fixnum) (_p04 : :fixnum)
   (_p05 : :fixnum) (_p06 : :fixnum) (_p07 : :fixnum) (_p08 : :fixnum)
   (_p09 : :fixnum) (_p10 : :fixnum) (_p11 : :fixnum) (_p12 : :fixnum)
   (_p13 : :fixnum) (_p14 : :fixnum) (_p15 : :fixnum) (_p16 : :fixnum)
   (waiters             :- :fixnum)
   (wake-comp-slot      :- :object))
  final: #t
  id: tao3k/kontinuum#serve-ev-stream)

(def %egress-enqueued      (make-atomic-fxbox 0))
(def %egress-wake-sent     (make-atomic-fxbox 0))
(def %egress-wake-skip     (make-atomic-fxbox 0))
(def %egress-dropped-late  (make-atomic-fxbox 0))
(def %egress-closed-total  (make-atomic-fxbox 0))
(def %egress-reclaim-wins  (make-atomic-fxbox 0))
(def %egress-reclaim-dups  (make-atomic-fxbox 0))

(def (%new-ev-stream) => %ev-stream
  (make-%ev-stream (new-lf-queue)
                   0 0 0 0
                   0 0 0 0 0 0 0 0
                   0 0 0 0 0 0 0 0
                   0 #f))

;; Inline MOP atomic fixnum fetch-add helpers (`seq_cst` for Dekker sync, `relaxed` for counters).
(def (%ev-add-active-pushes! (st : %ev-stream) (delta : :fixnum)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref %ev-stream st active-pushes sequentially-consistent) :fixnum))
           (prev (:- (struct-atomic-cas! %ev-stream st active-pushes cur (fx+ cur delta) sequentially-consistent) :fixnum)))
      (if (fx= prev cur) cur (lp)))))

(def (%ev-add-waiters! (st : %ev-stream) (delta : :fixnum)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref %ev-stream st waiters sequentially-consistent) :fixnum))
           (prev (:- (struct-atomic-cas! %ev-stream st waiters cur (fx+ cur delta) sequentially-consistent) :fixnum)))
      (if (fx= prev cur) cur (lp)))))

(def (%ev-inc-dropped! (st : %ev-stream)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref %ev-stream st dropped-after-close relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! %ev-stream st dropped-after-close cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%ensure-req-ev-stream! (r : gen-req)) => %ev-stream
  (let ((q (struct-atomic-ref gen-req r ev-queue acquire)))
    (if (and (pair? q) (%ev-stream? (car q)))
      (:- (car q) %ev-stream)
      (let* ((fresh (%new-ev-stream))
             (cand  (list fresh))
             (prev  (struct-atomic-cas! gen-req r ev-queue '() cand acquire-release)))
        (if (eq? prev '())
          fresh
          (if (and (pair? prev) (%ev-stream? (car prev)))
            (:- (car prev) %ev-stream)
            (let ((q2 (struct-atomic-ref gen-req r ev-queue acquire)))
              (:- (car q2) %ev-stream))))))))

(def (%ensure-fanout-ev-stream! (g : fanout-group)) => %ev-stream
  (let ((q (struct-atomic-ref fanout-group g mux-queue acquire)))
    (if (and (pair? q) (%ev-stream? (car q)))
      (:- (car q) %ev-stream)
      (let* ((fresh (%new-ev-stream))
             (cand  (list fresh))
             (prev  (struct-atomic-cas! fanout-group g mux-queue '() cand acquire-release)))
        (if (eq? prev '())
          fresh
          (if (and (pair? prev) (%ev-stream? (car prev)))
            (:- (car prev) %ev-stream)
            (let ((q2 (struct-atomic-ref fanout-group g mux-queue acquire)))
              (:- (car q2) %ev-stream))))))))

;; Zero-mutex, zero-condvar multi-waiter epoch broadcast via native 4-state `Completion`.
;; Dekker `seq_cst` ordering with waiter registration guarantees every parked waiter
;; observes either the enqueued item / `closed-b == 2` or a posted `Completion`.
(def (%ev-stream-notify-waiters! (st : %ev-stream)) => :void
  (if (fx> (:- (struct-atomic-ref %ev-stream st waiters sequentially-consistent) :fixnum) 0)
    (let ((prev (struct-atomic-swap! %ev-stream st wake-comp-slot #f sequentially-consistent)))
      (when (Completion? prev)
        (atomic-fxbox-fetch-add! %egress-wake-sent 1 (memory-order relaxed))
        (completion-try-post! (:- prev Completion) #t)))
    (atomic-fxbox-fetch-add! %egress-wake-skip 1 (memory-order relaxed)))
  (void))

;; Lock-free multi-waiter epoch join/install: piggybacks onto any already-armed
;; `Completion` for the current epoch so a single producer broadcast wakes ALL waiters.
(def (%ev-stream-arm-or-join-comp! (st : %ev-stream)) => Completion
  (let ((cur (struct-atomic-ref %ev-stream st wake-comp-slot sequentially-consistent)))
    (if (Completion? cur)
      (:- cur Completion)
      (let* ((cand (make-completion 'kont-egress-wake))
             (prev (struct-atomic-cas! %ev-stream st wake-comp-slot #f cand sequentially-consistent)))
        (if (Completion? prev)
          (:- prev Completion)
          cand)))))

(def (%ev-wait-comp! (comp : Completion) (timeout-s :? :flonum)) => :boolean
  (let ((dl (if (flonum? timeout-s)
              (##fl+ (host-clock-now-s) (:- timeout-s :flonum))
              #f)))
    (not (eq? (%completion-wait-deadline! comp dl %egress-timeout-sentinel)
              %egress-timeout-sentinel))))

;; Linearizable Dekker 2-phase close protocol via inline `active-pushes`.
;; Guarantees ZERO non-terminal ghost items enqueued after terminal `'done`
;; and unwind-safe `closing (1) -> closed (2)` completion so consumers never deadlock.
;; Returns #t if enqueued, #f if rejected because the stream is already closing/closed.
(def (%ev-stream-push! (st : %ev-stream) item (close? : :boolean)) => :boolean
  (if close?
    (if (fx= (:- (struct-atomic-cas! %ev-stream st closed-b 0 1 sequentially-consistent) :fixnum) 0)
      (unwind-protect
        (begin
          (let drain-lp ()
            (when (fx> (:- (struct-atomic-ref %ev-stream st active-pushes sequentially-consistent) :fixnum) 0)
              (host-thread-yield!)
              (drain-lp)))
          (lfq-enqueue! st.q item)
          (atomic-fxbox-fetch-add! %egress-enqueued 1 (memory-order sequentially-consistent))
          (atomic-fxbox-fetch-add! %egress-closed-total 1 (memory-order relaxed))
          #t)
        (begin
          (struct-atomic-set! %ev-stream st closed-b 2 sequentially-consistent)
          (%ev-stream-notify-waiters! st)))
      (begin
        (%ev-inc-dropped! st)
        (atomic-fxbox-fetch-add! %egress-dropped-late 1 (memory-order relaxed))
        #f))
    (begin
      (%ev-add-active-pushes! st 1)
      (unwind-protect
        (if (fx> (:- (struct-atomic-ref %ev-stream st closed-b sequentially-consistent) :fixnum) 0)
          (begin
            (%ev-inc-dropped! st)
            (atomic-fxbox-fetch-add! %egress-dropped-late 1 (memory-order relaxed))
            #f)
          (begin
            (lfq-enqueue! st.q item)
            (atomic-fxbox-fetch-add! %egress-enqueued 1 (memory-order sequentially-consistent))
            (%ev-stream-notify-waiters! st)
            #t))
        (%ev-add-active-pushes! st -1)))))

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
    (let ((q (struct-atomic-ref gen-req r ev-queue acquire)))
      (if (and (pair? q) (%ev-stream? (car q)))
        (fx> (:- (struct-atomic-ref %ev-stream (:- (car q) %ev-stream) closed-b acquire) :fixnum) 0)
        r.ev-closed?))))

(def (req-egress-waiter-count (req : gen-req)) => :fixnum
  (using (r req :- gen-req)
    (let ((q (struct-atomic-ref gen-req r ev-queue acquire)))
      (if (and (pair? q) (%ev-stream? (car q)))
        (:- (struct-atomic-ref %ev-stream (:- (car q) %ev-stream) waiters acquire) :fixnum)
        0))))

(def (req-egress-dropped-after-close (req : gen-req)) => :fixnum
  (using (r req :- gen-req)
    (let ((q (struct-atomic-ref gen-req r ev-queue acquire)))
      (if (and (pair? q) (%ev-stream? (car q)))
        (:- (struct-atomic-ref %ev-stream (:- (car q) %ev-stream) dropped-after-close acquire) :fixnum)
        0))))

(def (fanout-push-event! (fg : fanout-group) (choice-idx : :fixnum) (ev : :pair)) => :void
  (using (g fg :- fanout-group)
    (%ev-stream-push! (%ensure-fanout-ev-stream! g) (cons choice-idx ev) #f)
    (void)))

(def (fanout-pop-event-timeout! (fg : fanout-group) (timeout-s : :flonum)) => :pair
  (using (g fg :- fanout-group)
    (using (st (%ensure-fanout-ev-stream! g) :- %ev-stream)
      (let-values (((ok? item) (lfq-try-dequeue! st.q)))
        (if ok?
          (:- item :pair)
          (let ((dl (##fl+ (host-clock-now-s) timeout-s)))
            (%ev-add-waiters! st 1)
            (:- (with-unwind-protect
                  (lambda ()
                    (let loop ()
                      (let ((comp (%ev-stream-arm-or-join-comp! st)))
                        (let-values (((ok2? it2) (lfq-try-dequeue! st.q)))
                          (if ok2?
                            it2
                            (let ((rem (##fl- dl (host-clock-now-s))))
                              (if (##fl<= rem 0.0)
                                (cons -1 (cons 'timeout #f))
                                (let ((woke? (%ev-wait-comp! comp rem)))
                                  (let-values (((ok3? it3) (lfq-try-dequeue! st.q)))
                                    (cond
                                     (ok3? it3)
                                     ((not woke?) (cons -1 (cons 'timeout #f)))
                                     (else (loop))))))))))))
                  (lambda ()
                    (%ev-add-waiters! st -1)))
                :pair)))))))

(def (req-push-event! (req : gen-req) (ev : :pair)) => :void
  (using (r req :- gen-req)
    (let ((fg r.fanout))
      (if fg
        (fanout-push-event! fg r.choice-index ev)
        (let* ((done? (eq? (car ev) 'done))
               (st (%ensure-req-ev-stream! r)))
          (when (%ev-stream-push! st ev done?)
            (when done?
              (set! r.ev-closed? #t)))
          (void))))))

(def (%ev-closed-drain (st : %ev-stream)) => (Maybe :pair)
  (let-values (((ok? ev) (lfq-try-dequeue! st.q)))
    (if ok? (:- ev :pair) #f)))

(def (req-pop-event! (req : gen-req)) => (Maybe :pair)
  (using (r req :- gen-req)
    (using (st (%ensure-req-ev-stream! r) :- %ev-stream)
      (let-values (((ok? ev) (lfq-try-dequeue! st.q)))
        (cond
         (ok? (:- ev :pair))
         ((fx= (:- (struct-atomic-ref %ev-stream st closed-b sequentially-consistent) :fixnum) 2)
          (%ev-closed-drain st))
         (else
          (%ev-add-waiters! st 1)
          (let ((res
                 (with-unwind-protect
                   (lambda ()
                     (let loop ()
                       (let ((comp (%ev-stream-arm-or-join-comp! st)))
                         (let-values (((ok2? ev2) (lfq-try-dequeue! st.q)))
                           (cond
                            (ok2? ev2)
                            ((fx= (:- (struct-atomic-ref %ev-stream st closed-b sequentially-consistent) :fixnum) 2)
                             (%ev-closed-drain st))
                            (else
                             (%ev-wait-comp! comp #f)
                             (loop)))))))
                   (lambda ()
                     (%ev-add-waiters! st -1)))))
            (if (pair? res) (:- res :pair) #f))))))))

(def (req-pop-event-timeout! (req : gen-req) (timeout-s : :flonum)) => (Maybe :pair)
  (using (r req :- gen-req)
    (using (st (%ensure-req-ev-stream! r) :- %ev-stream)
      (let-values (((ok? ev) (lfq-try-dequeue! st.q)))
        (cond
         (ok? (:- ev :pair))
         ((fx= (:- (struct-atomic-ref %ev-stream st closed-b sequentially-consistent) :fixnum) 2)
          (%ev-closed-drain st))
         (else
          (let ((dl (##fl+ (host-clock-now-s) timeout-s)))
            (%ev-add-waiters! st 1)
            (let ((res
                   (with-unwind-protect
                     (lambda ()
                       (let loop ()
                         (let ((comp (%ev-stream-arm-or-join-comp! st)))
                           (let-values (((ok2? ev2) (lfq-try-dequeue! st.q)))
                             (cond
                              (ok2? ev2)
                              ((fx= (:- (struct-atomic-ref %ev-stream st closed-b sequentially-consistent) :fixnum) 2)
                               (%ev-closed-drain st))
                              (else
                               (let ((rem (##fl- dl (host-clock-now-s))))
                                 (if (##fl<= rem 0.0)
                                   (cons 'timeout #f)
                                   (let ((woke? (%ev-wait-comp! comp rem)))
                                     (let-values (((ok3? ev3) (lfq-try-dequeue! st.q)))
                                       (cond
                                        (ok3? ev3)
                                        ((fx= (:- (struct-atomic-ref %ev-stream st closed-b sequentially-consistent) :fixnum) 2)
                                         (%ev-closed-drain st))
                                        ((not woke?) (cons 'timeout #f))
                                        (else (loop)))))))))))))
                     (lambda ()
                       (%ev-add-waiters! st -1)))))
              (if (pair? res) (:- res :pair) #f)))))))))

(def (req-cancel! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (atomic-fxbox-set! r.cancelled? 1 (memory-order release))
    (void)))

(def (req-cancelled-now? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (fx> (atomic-fxbox-ref r.cancelled? (memory-order acquire)) 0)))

;; Exact-once inline atomic CAS ownership claim for `reclaim-req-resources!`.
;; Returns #t for the single winning actor and #f for all duplicate/concurrent callers.
(def (req-try-claim-reclaim! (req : gen-req)) => :boolean
  (using (r req :- gen-req)
    (using (st (%ensure-req-ev-stream! r) :- %ev-stream)
      (if (fx= (:- (struct-atomic-cas! %ev-stream st reclaim-claimed 0 1 sequentially-consistent) :fixnum) 0)
        (begin
          (atomic-fxbox-fetch-add! %egress-reclaim-wins 1 (memory-order relaxed))
          #t)
        (begin
          (atomic-fxbox-fetch-add! %egress-reclaim-dups 1 (memory-order relaxed))
          #f)))))

(def (req-reclaimed? (req : gen-req)) => :boolean
  (using (r req :- gen-req)
    (let ((q (struct-atomic-ref gen-req r ev-queue acquire)))
      (and (pair? q)
           (%ev-stream? (car q))
           (fx> (:- (struct-atomic-ref %ev-stream (:- (car q) %ev-stream) reclaim-claimed acquire) :fixnum) 0)))))
