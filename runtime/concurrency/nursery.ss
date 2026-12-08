;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Gerbil Scheme thread nurseries, work-stealing parallel combinators,
;;; synchronization barriers, and channels (`:std/sync/nursery`, `:std/sync/barrier`,
;;; `:std/sync/channel`).

(import "./atomic.ss"
        "./control.ss")

(export thread-runtime-kind
        with-thread-nursery
        spawn-in-nursery
        cancel-nursery!
        nursery-is-cancelled?
        parallel-range
        partition-disjoint-range
        parallel-for-each-range!
        parallel-map-list
        parallel-reduce-list
        make-sync-barrier
        sync-barrier-wait!
        make-msg-channel
        msg-channel-put
        msg-channel-get
        msg-channel-close)

(cond-expand
 (,(with-catch (lambda (_) #f)
     (lambda ()
       (import-module ':std/sync/nursery)
       (import-module ':std/sync/barrier)
       (import-module ':std/sync/channel)
       #t))
  (import :std/sync/nursery
          :std/sync/barrier
          :std/sync/channel)

  (def (thread-runtime-kind)
    => :symbol
    'unified-threads)

  (def (with-thread-nursery (proc : :procedure)) (with-nursery proc))
  (def (spawn-in-nursery n (thunk : :procedure)) (nursery-spawn n thunk))
  (def (cancel-nursery! n) (nursery-cancel! n))
  (def (nursery-is-cancelled? n) => :boolean (nursery-cancelled? n))
  (def (parallel-range (s : :fixnum) (e : :fixnum) (f : :procedure)) (parallel-for s e f))
  (def (parallel-map-list (f : :procedure) (xs : :list)) => :list (parallel-map f xs))
  (def (parallel-reduce-list (f : :procedure) init (comb : :procedure) (xs : :list))
    (parallel-reduce f init comb xs))

  (def (make-sync-barrier (n : :fixnum)) (make-barrier n))
  (def (sync-barrier-wait! bar) (barrier-post! bar) (barrier-wait! bar))
  (def (make-msg-channel (cap : :fixnum := 64)) (make-channel cap))
  (def (msg-channel-put ch v) (channel-put ch v))
  (def (msg-channel-get ch) (channel-get ch))
  (def (msg-channel-close ch) (channel-close ch)))

 (else
  (def (thread-runtime-kind)
    => :symbol
    'portable-threads)

  (defstruct %PortableNursery
    ((tgroup :- :t) (cancelled :- :t) (threads :- :list) (mx :- :mutex))
    final: #t)

  (def (cancel-nursery! (n :- %PortableNursery))
    (fx-counter-set! n.cancelled 1))

  (def (nursery-is-cancelled? (n :- %PortableNursery))
    => :boolean
    (fx> (fx-counter-ref n.cancelled) 0))

  (def (spawn-in-nursery (n :- %PortableNursery) (thunk : :procedure))
    (let ((th (make-thread thunk 'kont-thread n.tgroup)))
      (mutex-lock! n.mx)
      (set! n.threads (cons th n.threads))
      (mutex-unlock! n.mx)
      (thread-start! th)
      th))

  (def (with-thread-nursery (proc : :procedure))
    (let ((n (make-%PortableNursery (make-thread-group 'kont-nursery)
                                    (make-fx-counter 0)
                                    '()
                                    (make-mutex 'kont-nursery))))
      (with-cleanup
       (lambda ()
         (for-each (lambda (th) (with-catch (lambda (_e) (void)) (lambda () (thread-join! th))))
                   (%PortableNursery-threads n)))
       (lambda () (proc n)))))

  (def (parallel-range (start : :fixnum) (end : :fixnum) (f : :procedure))
    (with-thread-nursery
      (lambda (n)
        (let lp ((i start))
          (when (fx< i end)
            (let ((idx i)) (spawn-in-nursery n (lambda () (f idx))))
            (lp (fx+ i 1)))))))

  (def (parallel-map-list (f : :procedure) (xs : :list))
    => :list
    (let* ((items (list->vector xs))
           (len (vector-length items))
           (out (make-vector len #f)))
      (parallel-range 0 len (lambda (i) (vector-set! out i (f (vector-ref items i)))))
      (vector->list out)))

  (def (parallel-reduce-list (f : :procedure) init (comb : :procedure) (xs : :list))
    (let lp ((ms (parallel-map-list f xs)) (acc init))
      (if (null? ms) acc (lp (cdr ms) (comb acc (car ms))))))

  (defstruct %PortableBarrier ((count :- :fixnum) (arrived :- :fixnum) (mx :- :mutex) (cv :- :condvar)) final: #t)

  (def (make-sync-barrier (n : :fixnum))
    (make-%PortableBarrier n 0 (make-mutex 'bar) (make-condition-variable 'bar)))

  (def (sync-barrier-wait! (bar :- %PortableBarrier))
    (mutex-lock! bar.mx)
    (set! bar.arrived (fx+ bar.arrived 1))
    (if (fx>= bar.arrived bar.count)
      (begin
        (condition-variable-broadcast! bar.cv)
        (mutex-unlock! bar.mx))
      (let lp ()
        (if (fx>= bar.arrived bar.count)
          (mutex-unlock! bar.mx)
          (begin
            (mutex-unlock! bar.mx bar.cv)
            (mutex-lock! bar.mx)
            (lp))))))

  (defstruct %PortableChannel ((q :- :list) (closed? :- :boolean) (mx :- :mutex) (cv :- :condvar)) final: #t)

  (def (make-msg-channel (_cap : :fixnum := 64))
    (make-%PortableChannel '() #f (make-mutex 'ch) (make-condition-variable 'ch)))

  (def (msg-channel-put (ch :- %PortableChannel) val)
    (mutex-lock! ch.mx)
    (set! ch.q (append ch.q (list val)))
    (condition-variable-signal! ch.cv)
    (mutex-unlock! ch.mx))

  (def (msg-channel-get (ch :- %PortableChannel))
    (mutex-lock! ch.mx)
    (let lp ()
      (cond
       ((pair? ch.q)
        (let ((v (car ch.q))) (set! ch.q (cdr ch.q)) (mutex-unlock! ch.mx) v))
       (ch.closed? (mutex-unlock! ch.mx) #!eof)
       (else (mutex-unlock! ch.mx ch.cv) (mutex-lock! ch.mx) (lp)))))

  (def (msg-channel-close (ch :- %PortableChannel))
    (mutex-lock! ch.mx)
    (set! ch.closed? #t)
    (condition-variable-broadcast! ch.cv)
    (mutex-unlock! ch.mx))))

;; Exact zero-gap, zero-overlap static partition of `[0, count)` for lane `wid` of `workers`.
(def (partition-disjoint-range (count : :fixnum) (workers : :fixnum) (wid : :fixnum))
  (if (or (fx<= count 0) (fx<= workers 0) (fx< wid 0) (fx>= wid workers))
    (values 0 0)
    (values (:- (quotient (* count wid) workers) :fixnum)
            (:- (quotient (* count (+ wid 1)) workers) :fixnum))))

;; Unified Gerbil native-thread parallel range dispatch over `[0, count)`:
;; executes lane 0 inline on caller while spawning lanes `1 .. eff-w - 1`
;; inside `with-thread-nursery` directly on Gambit/Gerbil's M:N thread scheduler.
(def (parallel-for-each-range! (count : :fixnum) (workers : :fixnum) (worker-fn : :procedure))
  => :fixnum
  (let ((eff-w (if (fx<= count 0) 0 (fxmin count (fxmax 1 workers)))))
    (cond
     ((fx= eff-w 0) 0)
     ((fx= eff-w 1)
      (worker-fn 0 0 count)
      1)
     (else
      (with-thread-nursery
        (lambda (nursery)
          (let lp ((tid 1))
            (when (fx< tid eff-w)
              (let-values (((lo hi) (partition-disjoint-range count eff-w tid)))
                (when (fx< lo hi)
                  (let ((w tid))
                    (spawn-in-nursery nursery (lambda () (worker-fn w lo hi))))))
              (lp (fx+ tid 1))))
          (let-values (((lo0 hi0) (partition-disjoint-range count eff-w 0)))
            (when (fx< lo0 hi0)
              (worker-fn 0 lo0 hi0)))))
      eff-w))))
