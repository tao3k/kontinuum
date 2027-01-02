;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Persistent Gerbil Actor Worker Pool, Borrow-Fenced
;;; Default Pool Lease Slot, Unwind-Safe Epoch Barrier, and Monotonic Atomic
;;; Lane Scratch Registry (`runtime/thread-scheduler/actor-worker-pool.ss`).
;;;
;;; Built directly on native Gerbil `:std/sync` (`channel`, `completion`,
;;; `mutex-guard`, `atomic`, `threads`) so multicore execution remains entirely
;;; owned by the Gerbil actor/sync runtime. Mounted under Yuanxu Feature
;;; `(thread-scheduler +actor-worker-pool)` with strict
;;; `RUNTIME_IMPORTS_SERVER=0`, zero C/FFI imports, strict typed slots, and
;;; zero raw unguarded mutexes.

(import :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-dual-channel-guard clos-dispatch-guard-coherent?)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-spawn/name))

(export
  (struct-out actor-worker-pool)
  (struct-out actor-pool-lease-slot)
  (struct-out lane-scratch-registry)
  actor-worker-pool-epoch
  actor-worker-pool-closed?
  actor-worker-pool-teardown-fault-count
  reset-actor-worker-pool-teardown-fault-count!
  actor-worker-pool-register-start-hook!
  create-actor-worker-pool
  actor-worker-pool-close!
  actor-pool-for-each-range!
  actor-pool-map-vector!
  create-actor-pool-lease-slot
  actor-pool-lease-slot-closed?
  actor-pool-lease-slot-active-workers
  actor-pool-lease-slot-active-scratch-cap
  actor-pool-lease-slot-inflight
  actor-pool-lease-slot-metrics
  actor-pool-lease-ensure-borrow!
  actor-pool-lease-ensure-handle!
  actor-pool-lease-shutdown!
  actor-pool-lease-close!
  *default-actor-pool-lease-slot*
  ensure-default-actor-pool!
  shutdown-default-actor-pool!
  with-default-actor-pool
  default-actor-pool-for-each-range!
  default-actor-pool-map-vector!
  create-lane-scratch-registry
  lane-scratch-registry-ensure!
  lane-scratch-registry-capacity
  lane-scratch-registry-grow-count
  ActorWorkerPoolCoordinator.
  actor-worker-pool-coordinator-admissible-guarded?
  actor-worker-pool-coordinator-specialize-guarded)

;;; =========================================================================
;;; 1. Optional Worker-Actor Start Hook (Keeps RUNTIME_IMPORTS_SERVER=0)
;;; =========================================================================

(def %worker-start-hook-box (make-atomic-box #f))

;; Registers a process-level worker-actor startup hook (for example core
;; affinity placement installed by a serving-plane leaf caller) without
;; introducing any runtime-to-server import dependency.
(def (actor-worker-pool-register-start-hook! hook) => :void
  (atomic-box-set! %worker-start-hook-box
                   (if (procedure? hook) hook #f)
                   (memory-order release))
  (void))

;;; =========================================================================
;;; 2. Persistent Zero-Allocation Gerbil Actor Worker Pool
;;; =========================================================================

(defstruct actor-worker-pool
  ((workers      : :fixnum)
   (scratch-cap  : :fixnum)
   (req-chs      : :vector)
   done-ch
   (actors       : :vector)
   (scratch-bufs : :vector)
   (work-msgs    : :vector)
   dispatch-mu
   epoch-b
   closed-b)
  final: #t
  id: tao3k/kontinuum#actor-worker-pool)

(def (actor-worker-pool-epoch (pool : actor-worker-pool)) => :fixnum
  (using (p pool :- actor-worker-pool)
    (:- (atomic-fxbox-ref p.epoch-b (memory-order acquire)) :fixnum)))

(def (actor-worker-pool-closed? (pool : actor-worker-pool)) => :boolean
  (using (p pool :- actor-worker-pool)
    (fx= (:- (atomic-fxbox-ref p.closed-b (memory-order acquire)) :fixnum) 1)))

(def %actor-worker-pool-teardown-faults (make-atomic-fxbox 0))

(def (actor-worker-pool-teardown-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %actor-worker-pool-teardown-faults (memory-order acquire)) :fixnum))

(def (reset-actor-worker-pool-teardown-fault-count!) => :void
  (atomic-fxbox-set! %actor-worker-pool-teardown-faults 0 (memory-order release))
  (void))

(def (%pool-teardown-step! (thunk : :procedure)) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %actor-worker-pool-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda ()
      (thunk)
      (void))))

(def (%rollback-partial-spawn! (req-chs : :vector)
                               (actors : :vector)
                               done-ch
                               (started : :fixnum))
  => :void
  (let slp ((k 0))
    (when (fx< k started)
      (let ((rch (vector-ref req-chs k)))
        (when rch
          (%pool-teardown-step! (lambda () (channel-put rch 'shutdown)))))
      (slp (fx+ k 1))))
  (let jlp ((k 0))
    (when (fx< k started)
      (let ((act (vector-ref actors k)))
        (when act
          (%pool-teardown-step! (lambda () (host-thread-join! act)))))
      (let ((rch (vector-ref req-chs k)))
        (when rch
          (%pool-teardown-step! (lambda () (channel-close rch)))))
      (jlp (fx+ k 1))))
  (%pool-teardown-step! (lambda () (channel-close done-ch)))
  (void))

;; Spawn a persistent Gerbil actor worker pool with `workers >= 1` total lanes
;; (lane 0 runs inline on the caller; lanes `1 .. workers - 1` run on
;; persistent supervised worker actors receiving reusable work-packet vectors
;; over `:std/sync/channel`). Rolls back all partially started worker actors
;; and channels if startup faults.
(def (create-actor-worker-pool (workers : :fixnum)
                               (scratch-cap : :fixnum := 16)
                               on-worker-start: (on-worker-start #f)
                               before-worker-start: (before-worker-start #f))
  => actor-worker-pool
  (let* ((w (if (fx< workers 1) 1 workers))
         (cap (if (fx< scratch-cap 16) 16 scratch-cap))
         (bg (fx- w 1))
         (req-chs (make-vector bg #f))
         (done-ch (make-channel (fxmax 8 (fx* w 2))))
         (actors (make-vector bg #f))
         (scratch-bufs (make-vector w #f))
         (work-msgs (make-vector bg #f))
         (dispatch-mu (make-completion-fifo-gate 'kont-actor-pool-dispatch))
         (epoch-b (make-atomic-fxbox 0))
         (closed-b (make-atomic-fxbox 0))
         (start-hook (if (procedure? on-worker-start)
                       on-worker-start
                       (atomic-box-ref %worker-start-hook-box (memory-order acquire))))
         (started 0))
    (let slp ((i 0))
      (when (fx< i w)
        (vector-set! scratch-bufs i (make-s32vector cap 0))
        (slp (fx+ i 1))))
    (with-catch
      (lambda (err)
        (%rollback-partial-spawn! req-chs actors done-ch started)
        (raise err))
      (lambda ()
        (let blp ((k 0))
          (when (fx< k bg)
            (when (procedure? before-worker-start)
              (before-worker-start k))
            (let* ((tid (fx+ k 1))
                   (rch (make-channel 4))
                   (sbuf (vector-ref scratch-bufs tid))
                   (msg (make-vector 4 #f))
                   (act (host-thread-spawn/name
                          (list 'kont-actor-worker tid)
                          (lambda ()
                            (when (procedure? start-hook)
                              (with-catch
                                (lambda (e)
                                  (display (string-append "[actor-worker-pool] start-hook fault (tid="
                                                          (number->string tid) "): "
                                                          (error-message e) "\n")
                                           (host-console-error-port)))
                                start-hook))
                            (let loop ()
                              (let ((pkt (channel-get rch)))
                                (when (vector? pkt)
                                  (let ((ep (vector-ref pkt 0))
                                        (fn (vector-ref pkt 1))
                                        (lo (vector-ref pkt 2))
                                        (hi (vector-ref pkt 3)))
                                    (with-catch
                                      (lambda (err)
                                        (channel-put done-ch (cons ep err)))
                                      (lambda ()
                                        (fn tid sbuf lo hi)
                                        (channel-put done-ch ep))))
                                  (loop))))))))
              (vector-set! req-chs k rch)
              (vector-set! work-msgs k msg)
              (vector-set! actors k act)
              (set! started (fx+ started 1)))
            (blp (fx+ k 1))))))
    (make-actor-worker-pool w cap req-chs done-ch actors scratch-bufs work-msgs
                            dispatch-mu epoch-b closed-b)))

;; Exact-once idempotent shutdown serialized under `(only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)`:
;; signals every worker actor, joins all actors, and closes every channel.
(def (actor-worker-pool-close! (pool : actor-worker-pool)) => :void
  (using (p pool :- actor-worker-pool)
    (with-completion-fifo-gate p.dispatch-mu
      (when (fx= (:- (atomic-fxbox-compare-and-swap!
                       p.closed-b 0 1 (memory-order acquire-release))
                     :fixnum)
                 0)
        (let ((bg (vector-length p.req-chs)))
          (let slp ((k 0))
            (when (fx< k bg)
              (%pool-teardown-step!
                (lambda () (channel-put (vector-ref p.req-chs k) 'shutdown)))
              (slp (fx+ k 1))))
          (let jlp ((k 0))
            (when (fx< k bg)
              (%pool-teardown-step!
                (lambda () (host-thread-join! (vector-ref p.actors k))))
              (%pool-teardown-step!
                (lambda () (channel-close (vector-ref p.req-chs k))))
              (jlp (fx+ k 1))))
          (%pool-teardown-step! (lambda () (channel-close p.done-ch)))))
      (void))))

;; Drain `dispatched` completion tokens from `done-ch` for wave `ep`.
;; Returns first recorded barrier/worker error or `#f`.
(def (%drain-wave-tokens! done-ch (dispatched : :fixnum) (ep : :fixnum))
  (let ((worker-err #f))
    (let wlp ((rem dispatched))
      (when (fx> rem 0)
        (let ((got (channel-get done-ch)))
          (cond
           ((eof-object? got)
            (unless worker-err
              (set! worker-err (list 'actor-worker-pool-eof-token ep)))
            ;; Stop draining on closed channel EOF to avoid spinning.
            (set! rem 1))
           ((fixnum? got)
            (unless (fx= got ep)
              (unless worker-err
                (set! worker-err (list 'actor-worker-pool-epoch-mismatch got ep)))))
           ((pair? got)
            (unless (and (fixnum? (car got)) (fx= (car got) ep))
              (unless worker-err
                (set! worker-err (list 'actor-worker-pool-epoch-mismatch (car got) ep))))
            (unless worker-err
              (set! worker-err (cdr got))))
           (else
            (unless worker-err
              (set! worker-err (list 'actor-worker-pool-bad-token got ep))))))
        (wlp (fx- rem 1))))
    worker-err))

;; Execute `(worker-fn tid scratch-buf lo hi)` across static disjoint slices
;; covering `[0, n)`. Serialized under `(only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)` with unwind-safe
;; completion draining so partial dispatch or lane-0 faults never leave stale
;; epoch tokens in `done-ch`.
(def (actor-pool-for-each-range! (pool : actor-worker-pool)
                                 (n : :fixnum)
                                 (worker-fn : :procedure)
                                 active-w: (active-w : :fixnum := 0))
  => :fixnum
  (using (p pool :- actor-worker-pool)
    (:-
      (with-completion-fifo-gate p.dispatch-mu
        (when (actor-worker-pool-closed? pool)
          (error "actor-worker-pool is closed"))
        (if (fx<= n 0)
          0
          (let* ((w p.workers)
                 (req-w (if (or (fx<= active-w 0) (fx> active-w w)) w active-w))
                 (eff-w (if (fx< n req-w) n req-w))
                 (ep (fx+ (actor-worker-pool-epoch pool) 1)))
            (if (fx<= eff-w 1)
              (begin
                (atomic-fxbox-set! p.epoch-b ep (memory-order release))
                (worker-fn 0 (vector-ref p.scratch-bufs 0) 0 n)
                1)
              (let* ((chunk (fxquotient (fx+ n (fx- eff-w 1)) eff-w))
                     (dispatched 0)
                     (dispatch-err #f)
                     (lane0-err #f)
                     (worker-err #f))
                (atomic-fxbox-set! p.epoch-b ep (memory-order release))
                (unwind-protect
                  (begin
                    (with-catch
                      (lambda (e) (set! dispatch-err e))
                      (lambda ()
                        (let dlp ((tid 1))
                          (when (fx< tid eff-w)
                            (let* ((lo (fx* tid chunk))
                                   (hi-raw (fx+ lo chunk))
                                   (hi (if (fx< hi-raw n) hi-raw n)))
                              (when (fx< lo hi)
                                (let ((pkt (vector-ref p.work-msgs (fx- tid 1))))
                                  (vector-set! pkt 0 ep)
                                  (vector-set! pkt 1 worker-fn)
                                  (vector-set! pkt 2 lo)
                                  (vector-set! pkt 3 hi)
                                  (channel-put (vector-ref p.req-chs (fx- tid 1)) pkt)
                                  (set! dispatched (fx+ dispatched 1)))))
                            (dlp (fx+ tid 1))))))
                    (unless dispatch-err
                      (with-catch
                        (lambda (e) (set! lane0-err e))
                        (lambda ()
                          (let ((hi0 (if (fx< chunk n) chunk n)))
                            (worker-fn 0 (vector-ref p.scratch-bufs 0) 0 hi0))))))
                  ;; Mandatory unwind barrier: drain every woken worker actor token.
                  (when (fx> dispatched 0)
                    (set! worker-err (%drain-wave-tokens! p.done-ch dispatched ep))))
                (when dispatch-err (raise dispatch-err))
                (when lane0-err (raise lane0-err))
                (when worker-err
                  (if (pair? worker-err)
                    (error "actor-worker-pool barrier failure" worker-err)
                    (raise worker-err)))
                (fx+ dispatched 1))))))
      :fixnum)))

;; Zero-actor-spawn parallel map into caller-supplied `out` vector.
(def (actor-pool-map-vector! (pool : actor-worker-pool)
                             (fn : :procedure)
                             (items : :vector)
                             (out : :vector))
  => :vector
  (let ((n (vector-length items)))
    (actor-pool-for-each-range!
      pool n
      (lambda (_tid _sbuf lo hi)
        (let lp ((i lo))
          (when (fx< i hi)
            (vector-set! out i (fn i (vector-ref items i)))
            (lp (fx+ i 1))))))
    out))

;;; =========================================================================
;;; 3. Completion-Drained Borrow-Fenced Default Pool Lease Slot
;;; =========================================================================

(defstruct %actor-pool-lease-cell
  ((pool       : actor-worker-pool)
   (workers    : :fixnum)
   (gen        : :fixnum)
   (inflight   : :fixnum)
   (retiring?  : :boolean)
   drain-comp
   closed-b)
  final: #t
  id: tao3k/kontinuum#actor-pool-lease-cell)

(defstruct actor-pool-lease-slot
  (lifecycle-mu
   mu
   active-cell
   (next-gen : :fixnum)
   closed-b
   (metrics-vec : :vector))
  final: #t
  id: tao3k/kontinuum#actor-pool-lease-slot)

(def %lease-metric-borrows 0)
(def %lease-metric-resizes 1)
(def %lease-metric-drains  2)
(def %lease-metric-closes  3)
(def %lease-metric-rejects 4)

(def (%make-lease-metrics-vec) => :vector
  (vector (make-atomic-fxbox 0)
          (make-atomic-fxbox 0)
          (make-atomic-fxbox 0)
          (make-atomic-fxbox 0)
          (make-atomic-fxbox 0)))

(def (%lease-metric-inc! (slot : actor-pool-lease-slot) (idx : :fixnum)) => :void
  (using (s slot :- actor-pool-lease-slot)
    (atomic-fxbox-fetch-add! (vector-ref s.metrics-vec idx) 1 (memory-order relaxed)))
  (void))

(def (%lease-metric-get (slot : actor-pool-lease-slot) (idx : :fixnum)) => :fixnum
  (using (s slot :- actor-pool-lease-slot)
    (:- (atomic-fxbox-ref (vector-ref s.metrics-vec idx) (memory-order acquire)) :fixnum)))

(def (create-actor-pool-lease-slot) => actor-pool-lease-slot
  (make-actor-pool-lease-slot
    (make-completion-fifo-gate 'kont-actor-lease-lifecycle)
    (make-completion-fifo-gate 'kont-actor-lease-slot)
    #f
    0
    (make-atomic-fxbox 0)
    (%make-lease-metrics-vec)))

(def (actor-pool-lease-slot-closed? (slot : actor-pool-lease-slot)) => :boolean
  (using (s slot :- actor-pool-lease-slot)
    (fx= (:- (atomic-fxbox-ref s.closed-b (memory-order acquire)) :fixnum) 1)))

(def (actor-pool-lease-slot-active-workers (slot : actor-pool-lease-slot)) => :fixnum
  (using (s slot :- actor-pool-lease-slot)
    (:- (with-completion-fifo-gate s.mu
          (let ((c s.active-cell))
            (if (%actor-pool-lease-cell? c) (%actor-pool-lease-cell-workers (:- c %actor-pool-lease-cell)) 0)))
        :fixnum)))

(def (actor-pool-lease-slot-active-scratch-cap (slot : actor-pool-lease-slot)) => :fixnum
  (using (s slot :- actor-pool-lease-slot)
    (:- (with-completion-fifo-gate s.mu
          (let ((c s.active-cell))
            (if (%actor-pool-lease-cell? c)
              (actor-worker-pool-scratch-cap (%actor-pool-lease-cell-pool (:- c %actor-pool-lease-cell)))
              0)))
        :fixnum)))

(def (actor-pool-lease-slot-inflight (slot : actor-pool-lease-slot)) => :fixnum
  (using (s slot :- actor-pool-lease-slot)
    (:-
      (with-completion-fifo-gate s.mu
        (let ((c s.active-cell))
          (if (%actor-pool-lease-cell? c)
            (%actor-pool-lease-cell-inflight (:- c %actor-pool-lease-cell))
            0)))
      :fixnum)))

(def (actor-pool-lease-slot-metrics (slot : actor-pool-lease-slot))
  (hash ("borrows" (%lease-metric-get slot %lease-metric-borrows))
        ("resizes" (%lease-metric-get slot %lease-metric-resizes))
        ("drains"  (%lease-metric-get slot %lease-metric-drains))
        ("closes"  (%lease-metric-get slot %lease-metric-closes))
        ("rejects" (%lease-metric-get slot %lease-metric-rejects))
        ("active_workers" (actor-pool-lease-slot-active-workers slot))
        ("inflight" (actor-pool-lease-slot-inflight slot))
        ("closed" (actor-pool-lease-slot-closed? slot))))

(def (%retire-cell-locked! (cell : %actor-pool-lease-cell))
  (using (c cell :- %actor-pool-lease-cell)
    (set! c.retiring? #t)
    (if (fx> c.inflight 0)
      (let ((comp (or c.drain-comp (make-completion 'kont-actor-pool-drain))))
        (set! c.drain-comp comp)
        comp)
      #f)))

(def (%drain-and-close-cell! (slot : actor-pool-lease-slot)
                             (cell : %actor-pool-lease-cell)
                             drain-comp)
  => :void
  (when (Completion? drain-comp)
    (%lease-metric-inc! slot %lease-metric-drains)
    (completion-wait! drain-comp))
  (using (c cell :- %actor-pool-lease-cell)
    (when (fx= (:- (atomic-fxbox-compare-and-swap!
                     c.closed-b 0 1 (memory-order acquire-release))
                   :fixnum)
               0)
      (%lease-metric-inc! slot %lease-metric-closes)
      (actor-worker-pool-close! c.pool)))
  (void))

(def (%release-cell-borrow! (slot : actor-pool-lease-slot) (cell : %actor-pool-lease-cell))
  => :void
  (using ((s slot :- actor-pool-lease-slot)
          (c cell :- %actor-pool-lease-cell))
    (let ((wake-comp
           (with-completion-fifo-gate s.mu
             (when (fx> c.inflight 0)
               (set! c.inflight (fx- c.inflight 1)))
             (if (and c.retiring? (fx= c.inflight 0) (Completion? c.drain-comp))
               c.drain-comp
               #f))))
      (when (Completion? wake-comp)
        (completion-try-post! wake-comp #t))))
  (void))

;; Ensures an open active cell with at least `req-workers` lanes. When
;; `take-borrow?` is `#t`, atomically increments the returned cell's inflight
;; count before releasing `s.mu` so concurrent resize or shutdown must drain
;; this borrow via completion barrier before closing the pool.
(def (%lease-ensure-cell! (slot : actor-pool-lease-slot)
                          (req-workers : :fixnum)
                          (scratch-cap : :fixnum)
                          (take-borrow? : :boolean))
  => %actor-pool-lease-cell
  (let ((w-req (fxmax 1 req-workers))
        (cap (fxmax 16 scratch-cap)))
    (using (s slot :- actor-pool-lease-slot)
      (let ((fast
             (with-completion-fifo-gate s.mu
               (when (actor-pool-lease-slot-closed? slot)
                 (%lease-metric-inc! slot %lease-metric-rejects)
                 (error "actor-pool-lease-slot is closed"))
               (let ((c s.active-cell))
                 (if (and (%actor-pool-lease-cell? c)
                          (let ((cc (:- c %actor-pool-lease-cell)))
                            (and (not (actor-worker-pool-closed? (%actor-pool-lease-cell-pool cc)))
                                 (fx>= (%actor-pool-lease-cell-workers cc) w-req)
                                 (fx>= (actor-worker-pool-scratch-cap (%actor-pool-lease-cell-pool cc)) cap))))
                   (let ((cc (:- c %actor-pool-lease-cell)))
                     (when take-borrow?
                       (set! (%actor-pool-lease-cell-inflight cc)
                             (fx+ (%actor-pool-lease-cell-inflight cc) 1))
                       (%lease-metric-inc! slot %lease-metric-borrows))
                     cc)
                   #f)))))
        (if (%actor-pool-lease-cell? fast)
          (:- fast %actor-pool-lease-cell)
          (:-
            (with-completion-fifo-gate s.lifecycle-mu
              (let ((existing
                     (with-completion-fifo-gate s.mu
                       (when (actor-pool-lease-slot-closed? slot)
                         (%lease-metric-inc! slot %lease-metric-rejects)
                         (error "actor-pool-lease-slot is closed"))
                       (let ((c s.active-cell))
                         (if (and (%actor-pool-lease-cell? c)
                                  (let ((cc (:- c %actor-pool-lease-cell)))
                                    (and (not (actor-worker-pool-closed? (%actor-pool-lease-cell-pool cc)))
                                         (fx>= (%actor-pool-lease-cell-workers cc) w-req)
                                         (fx>= (actor-worker-pool-scratch-cap (%actor-pool-lease-cell-pool cc)) cap))))
                           (let ((cc (:- c %actor-pool-lease-cell)))
                             (when take-borrow?
                               (set! (%actor-pool-lease-cell-inflight cc)
                                     (fx+ (%actor-pool-lease-cell-inflight cc) 1))
                               (%lease-metric-inc! slot %lease-metric-borrows))
                             cc)
                           #f)))))
                (if (%actor-pool-lease-cell? existing)
                  existing
                  (let* ((cur-w (actor-pool-lease-slot-active-workers slot))
                         (cur-cap (actor-pool-lease-slot-active-scratch-cap slot))
                         (target-w (fxmax w-req (fxmax 1 cur-w)))
                         (target-cap (fxmax cap (fxmax 16 cur-cap)))
                         (np (create-actor-worker-pool target-w target-cap)))
                    (let-values (((new-cell old-cell old-drain)
                                  (with-catch
                                    (lambda (e)
                                      (%pool-teardown-step! (lambda () (actor-worker-pool-close! np)))
                                      (raise e))
                                    (lambda ()
                                      (with-completion-fifo-gate s.mu
                                        (when (actor-pool-lease-slot-closed? slot)
                                          (%lease-metric-inc! slot %lease-metric-rejects)
                                          (error "actor-pool-lease-slot is closed"))
                                        (let* ((prev s.active-cell)
                                               (gen (fx+ s.next-gen 1))
                                               (nc (make-%actor-pool-lease-cell
                                                     np target-w gen (if take-borrow? 1 0) #f #f (make-atomic-fxbox 0))))
                                          (set! s.next-gen gen)
                                          (set! s.active-cell nc)
                                          (when take-borrow? (%lease-metric-inc! slot %lease-metric-borrows))
                                          (if (%actor-pool-lease-cell? prev)
                                            (let ((pc (:- prev %actor-pool-lease-cell)))
                                              (%lease-metric-inc! slot %lease-metric-resizes)
                                              (values nc pc (%retire-cell-locked! pc)))
                                            (values nc #f #f))))))))
                      (when (%actor-pool-lease-cell? old-cell)
                        (with-catch
                          (lambda (e)
                            (when take-borrow? (%release-cell-borrow! slot new-cell))
                            (raise e))
                          (lambda ()
                            (%drain-and-close-cell! slot (:- old-cell %actor-pool-lease-cell) old-drain))))
                      new-cell)))))
            %actor-pool-lease-cell))))))

(def (actor-pool-lease-ensure-borrow! (slot : actor-pool-lease-slot)
                                      (req-workers : :fixnum)
                                      (thunk : :procedure)
                                      scratch-cap: (scratch-cap : :fixnum := 16))
  (let ((cell (%lease-ensure-cell! slot req-workers scratch-cap #t)))
    (unwind-protect
      (thunk (%actor-pool-lease-cell-pool cell))
      (%release-cell-borrow! slot cell))))

(def (actor-pool-lease-ensure-handle! (slot : actor-pool-lease-slot)
                                      (req-workers : :fixnum := 4)
                                      scratch-cap: (scratch-cap : :fixnum := 16))
  => actor-worker-pool
  (let ((cell (%lease-ensure-cell! slot req-workers scratch-cap #f)))
    (%actor-pool-lease-cell-pool cell)))

;; Retires the current pool, waits on its completion drain barrier until all
;; inflight borrows reach zero, and closes it exact-once while keeping `slot`
;; open for subsequent reuse.
(def (actor-pool-lease-shutdown! (slot : actor-pool-lease-slot)) => :void
  (using (s slot :- actor-pool-lease-slot)
    (with-completion-fifo-gate s.lifecycle-mu
      (let-values (((old-cell drain-comp)
                    (with-completion-fifo-gate s.mu
                      (let ((c s.active-cell))
                        (set! s.active-cell #f)
                        (if (%actor-pool-lease-cell? c)
                          (let ((cc (:- c %actor-pool-lease-cell)))
                            (values cc (%retire-cell-locked! cc)))
                          (values #f #f))))))
        (when (%actor-pool-lease-cell? old-cell)
          (%drain-and-close-cell! slot (:- old-cell %actor-pool-lease-cell) drain-comp)))
      (void))))

;; Permanently closes `slot`: flips closed fence, retires any active pool,
;; drains inflight borrows to zero, and closes the pool exact-once.
(def (actor-pool-lease-close! (slot : actor-pool-lease-slot)) => :void
  (using (s slot :- actor-pool-lease-slot)
    (atomic-fxbox-swap! s.closed-b 1 (memory-order acquire-release))
    (actor-pool-lease-shutdown! slot)))

;;; =========================================================================
;;; 4. Authoritative Process-Global Default Pool Lease Operations
;;; =========================================================================

(def *default-actor-pool-lease-slot* (create-actor-pool-lease-slot))

(def (ensure-default-actor-pool! (workers : :fixnum := 4)) => actor-worker-pool
  (actor-pool-lease-ensure-handle! *default-actor-pool-lease-slot* workers))
(def (shutdown-default-actor-pool!) => :void
  (actor-pool-lease-shutdown! *default-actor-pool-lease-slot*))
(def (with-default-actor-pool (workers : :fixnum) (fn : :procedure))
  (actor-pool-lease-ensure-borrow! *default-actor-pool-lease-slot* workers fn))
(def (default-actor-pool-for-each-range! (workers : :fixnum) (n : :fixnum) (worker-fn : :procedure)
                                         active-w: (active-w : :fixnum := 0)) => :fixnum
  (:- (actor-pool-lease-ensure-borrow! *default-actor-pool-lease-slot* workers
        (lambda (pool) (actor-pool-for-each-range! pool n worker-fn active-w: active-w))) :fixnum))
(def (default-actor-pool-map-vector! (workers : :fixnum) (fn : :procedure) (items : :vector) (out : :vector)) => :vector
  (:- (actor-pool-lease-ensure-borrow! *default-actor-pool-lease-slot* workers
        (lambda (pool) (actor-pool-map-vector! pool fn items out))) :vector))

;;; =========================================================================
;;; 5. Monotonic Acquire/Release Atomic Per-Lane Scratch Registry
;;; =========================================================================

(defstruct lane-scratch-registry
  (mu
   lanes-box
   (factory : :procedure)
   grow-count-b)
  final: #t
  id: tao3k/kontinuum#lane-scratch-registry)

(def (create-lane-scratch-registry (factory : :procedure)) => lane-scratch-registry
  (make-lane-scratch-registry
    (make-completion-fifo-gate 'kont-lane-scratch-registry)
    (make-atomic-box '#())
    factory
    (make-atomic-fxbox 0)))

(def (lane-scratch-registry-capacity (reg : lane-scratch-registry)) => :fixnum
  (using (r reg :- lane-scratch-registry)
    (vector-length (:- (atomic-box-ref r.lanes-box (memory-order acquire)) :vector))))

(def (lane-scratch-registry-grow-count (reg : lane-scratch-registry)) => :fixnum
  (using (r reg :- lane-scratch-registry)
    (:- (atomic-fxbox-ref r.grow-count-b (memory-order acquire)) :fixnum)))

;; Wait-free acquire fast path; monotonic prefix-preserving growth under
;; `(only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)` with release publication on growth.
(def (lane-scratch-registry-ensure! (reg : lane-scratch-registry) (n-lanes : :fixnum)) => :vector
  (let ((req (fxmax 0 n-lanes)))
    (using (r reg :- lane-scratch-registry)
      (let ((cur (:- (atomic-box-ref r.lanes-box (memory-order acquire)) :vector)))
        (if (fx>= (vector-length cur) req)
          cur
          (:-
            (with-completion-fifo-gate r.mu
              (let ((v (:- (atomic-box-ref r.lanes-box (memory-order acquire)) :vector)))
                (if (fx>= (vector-length v) req)
                  v
                  (let* ((old-n (vector-length v))
                         (nv (make-vector req #f)))
                    (let cp ((i 0))
                      (when (fx< i old-n)
                        (vector-set! nv i (vector-ref v i))
                        (cp (fx+ i 1))))
                    (let mk ((i old-n))
                      (when (fx< i req)
                        (vector-set! nv i (r.factory))
                        (mk (fx+ i 1))))
                    (atomic-box-set! r.lanes-box nv (memory-order release))
                    (atomic-fxbox-fetch-add! r.grow-count-b 1 (memory-order release))
                    nv))))
            :vector))))))

;;; =========================================================================
;;; 6. Tracked CLOS-MOP Single-Authority Coordinator Prototype
;;; =========================================================================

(.def (ActorWorkerPoolCoordinator. self [AlgorithmEngineBase.])
  feature-name:          'thread-scheduler-single-authority-actor-worker-pool
  implementation-name:   'thread-scheduler-borrow-fenced-actor-worker-pool
  zero-ulp-exact?:       #t
  create-pool:           create-actor-worker-pool
  close-pool!:           actor-worker-pool-close!
  for-each-range!:       actor-pool-for-each-range!
  map-vector!:           actor-pool-map-vector!
  create-lease-slot:     create-actor-pool-lease-slot
  ensure-borrow!:        actor-pool-lease-ensure-borrow!
  shutdown-lease!:       actor-pool-lease-shutdown!
  close-lease!:          actor-pool-lease-close!
  create-lane-registry:  create-lane-scratch-registry
  ensure-lanes!:         lane-scratch-registry-ensure!
  default-lease-slot:    *default-actor-pool-lease-slot*)

(force-object ActorWorkerPoolCoordinator.)

(defmethod/tracked (engine-contract-admissible?
                     (eng (prototype ActorWorkerPoolCoordinator.))
                     ctx)
  (qualifier contract-and)
  (let* ((slot-pair (and (list? ctx) (assq 'lease-slot ctx)))
         (slot (if slot-pair (cdr slot-pair) *default-actor-pool-lease-slot*))
         (pool-pair (and (list? ctx) (assq 'pool ctx)))
         (pool (and pool-pair (cdr pool-pair)))
         (w-pair (and (list? ctx) (assq 'workers ctx)))
         (w (if (and w-pair (fixnum? (cdr w-pair))) (:- (cdr w-pair) :fixnum) 1)))
    (and (fx>= w 1)
         (or (not (actor-pool-lease-slot? slot))
             (not (actor-pool-lease-slot-closed? (:- slot actor-pool-lease-slot))))
         (or (not pool)
             (not (actor-worker-pool? pool))
             (not (actor-worker-pool-closed? (:- pool actor-worker-pool)))))))

(defmethod/tracked (engine-capabilities (eng (prototype ActorWorkerPoolCoordinator.)))
  (qualifier policy-append)
  '(persistent-zero-alloc-actor-worker-pool
    borrow-fenced-default-pool-lease
    partial-spawn-rollback
    unwind-safe-epoch-barrier
    monotonic-atomic-lane-registry))

(defmethod/tracked (engine-specialize
                     (eng (prototype ActorWorkerPoolCoordinator.))
                     (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'bounded-cold-novelty-actor-worker-pool)
        (cons 'borrow-drain-barrier? #t)
        (cons 'unwind-epoch-drain? #t)
        (cons 'monotonic-lane-registry? #t)))

(defmethod/tracked (engine-specialize
                     (eng (prototype ActorWorkerPoolCoordinator.))
                     (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'low-latency-recurrent-barrier-actor-worker-pool)
        (cons 'borrow-drain-barrier? #t) (cons 'unwind-epoch-drain? #t) (cons 'monotonic-lane-registry? #t)))

(def %actor-pool-admissible-guard
  (make-clos-dual-channel-guard 'engine-contract-admissible? engine-contract-admissible?$clos-generic))
(def %actor-pool-specialize-guard
  (make-clos-dual-channel-guard 'engine-specialize engine-specialize$clos-generic))

(def (actor-worker-pool-coordinator-admissible-guarded? eng ctx) => :boolean
  (if (and (eq? eng ActorWorkerPoolCoordinator.) (clos-dispatch-guard-coherent? %actor-pool-admissible-guard))
    (let* ((slot-p (and (list? ctx) (assq 'lease-slot ctx))) (slot (if slot-p (cdr slot-p) *default-actor-pool-lease-slot*))
           (pool-p (and (list? ctx) (assq 'pool ctx))) (pool (and pool-p (cdr pool-p)))
           (w-p (and (list? ctx) (assq 'workers ctx))) (w (if (and w-p (fixnum? (cdr w-p))) (:- (cdr w-p) :fixnum) 1)))
      (and (fx>= w 1)
           (or (not (actor-pool-lease-slot? slot)) (not (actor-pool-lease-slot-closed? (:- slot actor-pool-lease-slot))))
           (or (not pool) (not (actor-worker-pool? pool)) (not (actor-worker-pool-closed? (:- pool actor-worker-pool))))))
    (and (engine-contract-admissible? eng ctx) #t)))

(def (actor-worker-pool-coordinator-specialize-guarded eng regime)
  (if (and (eq? eng ActorWorkerPoolCoordinator.) (clos-dispatch-guard-coherent? %actor-pool-specialize-guard))
    (cond
      ((eq? regime ColdNoveltyServingRegime.)
       '((mode . bounded-cold-novelty-actor-worker-pool) (borrow-drain-barrier? . #t) (unwind-epoch-drain? . #t) (monotonic-lane-registry? . #t)))
      ((eq? regime RecurrentBarrierServingRegime.)
       '((mode . low-latency-recurrent-barrier-actor-worker-pool) (borrow-drain-barrier? . #t) (unwind-epoch-drain? . #t) (monotonic-lane-registry? . #t)))
      (else (engine-specialize eng regime)))
    (engine-specialize eng regime)))
