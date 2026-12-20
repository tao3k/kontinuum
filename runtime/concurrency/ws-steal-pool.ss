;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/concurrency
;;; Feature:   ActorRaceQuorumStreamProtocol
;;;
;;; Persistent Chase-Lev `WSDeque` Native Adaptive-Spin Actor Overlap Pool &
;;; Borrow-Fenced Default Pool (`runtime/concurrency/ws-steal-pool.ss`).
;;;
;;; Implements `REQ-ANIP-1` and `REQ-NARQS-4`:
;;;   - Eliminates `err-mu` via lock-free inline atomic CAS (`#f -> err`).
;;;   - Stores hot wave counters and lease counts as inline MOP atomic slots.
;;;   - Runs background Chase-Lev workers as native `spawn-actor` threads with
;;;     eager `(actor-local-state)` and `(mailbox-take-deadline! #f)` woken by
;;;     `thread-send-fast!`.
;;;   - Zero `make-condition-variable`, zero `thread-sleep!`, zero FFI.

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-yield!))

(export (struct-out ws-steal-pool)
        (struct-out ws-async-handle)
        create-ws-steal-pool
        ws-steal-pool-close!
        ws-pool-for-each-range!
        ws-pool-submit-async!
        ws-pool-async-ready?
        ws-pool-async-wait-ready!
        ws-pool-await-async!
        ws-steal-pool-stats
        ws-steal-pool-teardown-fault-count
        reset-ws-steal-pool-teardown-fault-count!
        ensure-default-ws-pool!
        with-default-ws-pool
        default-ws-pool-for-each-range!
        default-ws-pool-submit-async!
        default-ws-pool-active-workers
        default-ws-pool-inflight
        shutdown-default-ws-pool!)

(def (%new-ws-deque (cap : :fixnum)) (make-ws-deque cap))
(def (%wsd-push! dq val) => :boolean (ws-deque-push! dq val))
(def (%wsd-pop! dq) (ws-deque-try-pop! dq))
(def (%wsd-steal! dq) (ws-deque-try-steal! dq))

;; Packs `(lo, hi)` (28-bit each, supports up to 268M elements) into one unboxed fixnum.
(def (%pack-chunk (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (fxior (fxarithmetic-shift-left lo 28) (fxand hi #xFFFFFFF)))
(def (%chunk-lo (pk : :fixnum)) => :fixnum (fxarithmetic-shift-right pk 28))
(def (%chunk-hi (pk : :fixnum)) => :fixnum (fxand pk #xFFFFFFF))

(defstruct ws-steal-pool
  ((workers        : :fixnum)
   (deques         : :vector)
   overflow-q
   (threads        : :vector)
   (scratch-bufs   : :vector)
   (dispatch-mu    : :t)
   (done-ch        : :object)   ;; native `:std/sync/channel` completion barrier
   (epoch          :- :fixnum)
   (closed?        :- :boolean)
   ;; Cache-line padding before hot inline MOP atomic wave slots (zero `err-mu`)
   (_p1 : :fixnum) (_p2 : :fixnum) (_p3 : :fixnum) (_p4 : :fixnum)
   (_p5 : :fixnum) (_p6 : :fixnum) (_p7 : :fixnum) (_p8 : :fixnum)
   (active-fn      : :t)        ;; inline atomic wave procedure
   (active-err     : :t)        ;; inline atomic first wave error (`#f -> err` CAS)
   (active-rem     :- :fixnum)
   (active-bg      :- :fixnum)
   (closed-slot    :- :fixnum)
   (stat-waves           :- :fixnum)
   (stat-chunks          :- :fixnum)
   (stat-steals          :- :fixnum)
   (stat-overflows       :- :fixnum)
   (stat-teardown-faults :- :fixnum))
  final: #t
  id: tao3k/kontinuum#ws-steal-pool)

(def %ws-steal-pool-teardown-faults (make-atomic-fxbox 0))

(def (ws-steal-pool-teardown-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %ws-steal-pool-teardown-faults (memory-order acquire)) :fixnum))

(def (reset-ws-steal-pool-teardown-fault-count!) => :void
  (atomic-fxbox-set! %ws-steal-pool-teardown-faults 0 (memory-order release))
  (void))

(def (%ws-inc-teardown-faults! pool-opt) => :void
  (atomic-fxbox-fetch-add! %ws-steal-pool-teardown-faults 1 (memory-order relaxed))
  (when (ws-steal-pool? pool-opt)
    (let ((p (:- pool-opt ws-steal-pool)))
      (let lp ()
        (let* ((cur  (:- (struct-atomic-ref ws-steal-pool p stat-teardown-faults relaxed) :fixnum))
               (prev (:- (struct-atomic-cas! ws-steal-pool p stat-teardown-faults cur (fx+ cur 1) relaxed) :fixnum)))
          (unless (fx= prev cur) (lp))))))
  (void))

(def (%ws-teardown-step! pool-opt (thunk : :procedure)) => :void
  (with-catch
    (lambda (_e)
      (%ws-inc-teardown-faults! pool-opt))
    (lambda ()
      (thunk)
      (void))))

(def (%ws-add-rem! (p : ws-steal-pool) (d : :fixnum)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref ws-steal-pool p active-rem acquire) :fixnum))
           (prev (:- (struct-atomic-cas! ws-steal-pool p active-rem cur (fx+ cur d) acquire-release) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%ws-inc-waves! (p : ws-steal-pool)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref ws-steal-pool p stat-waves relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! ws-steal-pool p stat-waves cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%ws-add-chunks! (p : ws-steal-pool) (d : :fixnum)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref ws-steal-pool p stat-chunks relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! ws-steal-pool p stat-chunks cur (fx+ cur d) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%ws-inc-steals! (p : ws-steal-pool)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref ws-steal-pool p stat-steals relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! ws-steal-pool p stat-steals cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%ws-inc-overflows! (p : ws-steal-pool)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref ws-steal-pool p stat-overflows relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! ws-steal-pool p stat-overflows cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

;; Lock-free first-error capture (eliminates `err-mu`).
(def (%ws-record-err! (p : ws-steal-pool) err) => :void
  (struct-atomic-cas! ws-steal-pool p active-err #f err acquire-release)
  (void))

(def (%ws-try-grab-chunk (pl : ws-steal-pool) (tid : :fixnum) (eff-w : :fixnum))
  (using (p pl :- ws-steal-pool)
    (let-values (((ok? pk) (%wsd-pop! (vector-ref p.deques tid))))
      (if ok?
        (values #t pk #f)
        (let-values (((ov? opk) (lf-queue-try-dequeue! p.overflow-q)))
          (if ov?
            (values #t opk #f)
            (let steal-lp ((off 1 :- :fixnum))
              (if (fx>= off eff-w)
                (values #f 0 #f)
                (let* ((vic (fxremainder (fx+ tid off) eff-w)))
                  (let-values (((st? spk) (%wsd-steal! (vector-ref p.deques vic))))
                    (if st?
                      (values #t spk #t)
                      (steal-lp (fx+ off 1)))))))))))))

(def (%ws-drain-wave! (pl : ws-steal-pool) (tid : :fixnum) (eff-w : :fixnum) (fn : :procedure))
  => :void
  (using (p pl :- ws-steal-pool)
    (let ((sbuf (vector-ref p.scratch-bufs tid)))
      (let lp ((misses 0 :- :fixnum))
        (when (fx> (:- (struct-atomic-ref ws-steal-pool p active-rem acquire) :fixnum) 0)
          (let-values (((ok? pk stolen?) (%ws-try-grab-chunk p tid eff-w)))
            (if ok?
              (begin
                (when stolen? (%ws-inc-steals! p))
                (with-catch
                  (lambda (e) (%ws-record-err! p e))
                  (lambda ()
                    (let ((ipk (:- pk :fixnum)))
                      (fn tid sbuf (%chunk-lo ipk) (%chunk-hi ipk)))))
                (%ws-add-rem! p -1)
                (lp 0))
              (begin
                (when (fx>= misses 2) (host-thread-yield!))
                (lp (fx+ misses 1)))))))))
  (void))

(def (%ws-rollback-threads! pool-opt (ths : :vector) (started : :fixnum)) => :void
  (let slp ((k 0 :- :fixnum))
    (when (fx< k started)
      (let ((th (vector-ref ths k)))
        (when (thread? th)
          (%ws-teardown-step! pool-opt (lambda () (thread-send-fast! (:- th :thread) 'shutdown)))))
      (slp (fx+ k 1))))
  (let jlp ((k 0 :- :fixnum))
    (when (fx< k started)
      (let ((th (vector-ref ths k)))
        (when (thread? th)
          (%ws-teardown-step! pool-opt (lambda () (host-thread-join! (:- th :thread))))))
      (jlp (fx+ k 1))))
  (void))

(def (create-ws-steal-pool (workers : :fixnum)
                           (deque-cap : :fixnum := 256)
                           (scratch-cap : :fixnum := 16))
  => ws-steal-pool
  (let* ((w    (fxmax 1 workers))
         (bg   (fx- w 1))
         (cap  (fxmax 16 deque-cap))
         (scap (fxmax 16 scratch-cap))
         (dqs  (make-vector w #f))
         (sbs  (make-vector w #f))
         (ths  (make-vector bg #f))
         (dch  (make-channel (fxmax 1 bg)))
         (pool (make-ws-steal-pool
                 w dqs (make-lf-queue) ths sbs
                 (make-completion-fifo-gate 'kont-ws-dispatch)
                 dch
                 0 #f
                 0 0 0 0 0 0 0 0
                 #f #f 0 0 0 0 0 0 0 0)))
    (let ilp ((i 0 :- :fixnum))
      (when (fx< i w)
        (vector-set! dqs i (%new-ws-deque cap))
        (vector-set! sbs i (make-s32vector scap 0))
        (ilp (fx+ i 1))))
    (let ((started 0))
      (with-catch
        (lambda (e)
          (%ws-rollback-threads! pool ths started)
          (raise e))
        (lambda ()
          (let blp ((k 0 :- :fixnum))
            (when (fx< k bg)
              (let* ((tid (fx+ k 1))
                     (th  (spawn-actor
                            (lambda ()
                              ;; Eagerly initialize `ActorState` so `thread-send-fast!` bumps
                              ;; `inbox-seq` and `mailbox-take-deadline!` spins 96x before park.
                              (actor-local-state)
                              (let wlp ()
                                (let ((msg (mailbox-take-deadline! #f)))
                                  (when (pair? msg)
                                    (let ((ep    (:- (car msg) :fixnum))
                                          (eff-w (:- (cdr msg) :fixnum))
                                          (fn    (struct-atomic-ref ws-steal-pool pool active-fn acquire)))
                                      (unwind-protect
                                        (when (procedure? fn)
                                          (%ws-drain-wave! pool tid eff-w (:- fn :procedure)))
                                        (channel-put dch ep)))
                                    (wlp)))))
                            '() 'kont-ws-worker #f)))
                (vector-set! ths k th)
                (set! started (fx+ k 1))
                (blp (fx+ k 1))))))))
    pool))

(def (ws-steal-pool-close! (pool : ws-steal-pool)) => :void
  (using (p pool :- ws-steal-pool)
    (with-completion-fifo-gate p.dispatch-mu
      (when (fx= (:- (struct-atomic-cas! ws-steal-pool p closed-slot 0 1 acquire-release) :fixnum) 0)
        (set! p.closed? #t)
        (let ((bg (vector-length p.threads)))
          (let slp ((k 0 :- :fixnum))
            (when (fx< k bg)
              (%ws-teardown-step! p (lambda () (thread-send-fast! (vector-ref p.threads k) 'shutdown)))
              (slp (fx+ k 1))))
          (let jlp ((k 0 :- :fixnum))
            (when (fx< k bg)
              (%ws-teardown-step! p (lambda () (host-thread-join! (vector-ref p.threads k))))
              (jlp (fx+ k 1))))))))
  (void))

;; Dynamically load-balanced `[0, n)` execution across Chase-Lev `WSDeque`s.
;; Unwind-drains every woken worker from `done-ch` before releasing `dispatch-mu`.
(def (ws-pool-for-each-range! (pool : ws-steal-pool)
                              (n : :fixnum)
                              (worker-fn : :procedure)
                              (chunk-size : :fixnum := 0))
  => :fixnum
  (using (p pool :- ws-steal-pool)
    (:-
      (with-completion-fifo-gate p.dispatch-mu
        (when (or p.closed? (fx= (:- (struct-atomic-ref ws-steal-pool p closed-slot acquire) :fixnum) 1))
          (error "ws-steal-pool is closed"))
        (if (fx<= n 0)
          0
          (let* ((eff-w (fxmin p.workers n)))
            (%ws-inc-waves! p)
            (if (fx<= eff-w 1)
              (begin
                (set! p.epoch (fx+ p.epoch 1))
                (%ws-add-chunks! p 1)
                (worker-fn 0 (vector-ref p.scratch-bufs 0) 0 n)
                1)
              (let* ((ep    (fx+ p.epoch 1))
                     (csize (if (fx> chunk-size 0)
                              chunk-size
                              (fxmax 1 (fxquotient n (fx* eff-w 4)))))
                     (bg    (fx- eff-w 1))
                     (nchk  0)
                     (woken 0))
                (set! p.epoch ep)
                (struct-atomic-set! ws-steal-pool p active-fn worker-fn release)
                (struct-atomic-set! ws-steal-pool p active-err #f release)
                (let slp ((lo 0 :- :fixnum) (ci 0 :- :fixnum))
                  (when (fx< lo n)
                    (let* ((hi  (fxmin n (fx+ lo csize)))
                           (pk  (%pack-chunk lo hi))
                           (dst (fxremainder ci eff-w)))
                      (unless (%wsd-push! (vector-ref p.deques dst) pk)
                        (lf-queue-enqueue! p.overflow-q pk)
                        (%ws-inc-overflows! p))
                      (set! nchk (fx+ nchk 1))
                      (slp hi (fx+ ci 1)))))
                (%ws-add-chunks! p nchk)
                (struct-atomic-set! ws-steal-pool p active-bg bg release)
                (struct-atomic-set! ws-steal-pool p active-rem nchk release)
                (unwind-protect
                  (begin
                    (let ((wake-msg (cons ep eff-w)))
                      (let wlp ((k 0 :- :fixnum))
                        (when (fx< k bg)
                          (thread-send-fast! (vector-ref p.threads k) wake-msg)
                          (set! woken (fx+ woken 1))
                          (wlp (fx+ k 1)))))
                    (%ws-drain-wave! p 0 eff-w worker-fn))
                  (begin
                    (let dlp ((d 0 :- :fixnum))
                      (when (fx< d woken)
                        (channel-get p.done-ch)
                        (dlp (fx+ d 1))))
                    (struct-atomic-set! ws-steal-pool p active-fn #f release)))
                (let ((err (struct-atomic-ref ws-steal-pool p active-err acquire)))
                  (struct-atomic-set! ws-steal-pool p active-err #f release)
                  (when err (raise err)))
                eff-w)))))
      :fixnum)))

;; Non-blocking async overlap handle with wait-free release/acquire readiness probe
;; and zero-CPU event-driven `:std/sync/completion` wakeup.
(defstruct ws-async-handle
  ((thread    : :thread)
   done-flag
   (done-comp : Completion))
  final: #t
  id: tao3k/kontinuum#ws-async-handle)

(def (ws-pool-async-ready? (h : ws-async-handle)) => :boolean
  (using (ah h :- ws-async-handle)
    (fx= (:- (atomic-fxbox-ref ah.done-flag (memory-order acquire)) :fixnum) 1)))

(def (ws-pool-async-wait-ready! (h : ws-async-handle)) => :void
  (using (ah h :- ws-async-handle)
    (unless (fx= (:- (atomic-fxbox-ref ah.done-flag (memory-order acquire)) :fixnum) 1)
      (completion-wait! ah.done-comp)))
  (void))

(def (ws-pool-submit-async! (pool : ws-steal-pool)
                            (n : :fixnum)
                            (worker-fn : :procedure)
                            (chunk-size : :fixnum := 0))
  => ws-async-handle
  (let* ((done-b (make-atomic-fxbox 0))
         (done-c (make-completion 'kont-ws-async-done))
         (th     (spawn-actor
                   (lambda ()
                     (unwind-protect
                       (ws-pool-for-each-range! pool n worker-fn chunk-size)
                       (begin
                         (atomic-fxbox-set! done-b 1 (memory-order release))
                         (completion-try-post! done-c #t))))
                   '() 'kont-ws-overlap #f)))
    (make-ws-async-handle th done-b done-c)))

(def (ws-pool-await-async! (h : ws-async-handle)) => :fixnum
  (using (ah h :- ws-async-handle)
    (:- (host-thread-join! ah.thread) :fixnum)))

(def (ws-steal-pool-stats (pool : ws-steal-pool))
  (using (p pool :- ws-steal-pool)
    `((workers . ,p.workers)
      (waves_total . ,(:- (struct-atomic-ref ws-steal-pool p stat-waves acquire) :fixnum))
      (chunks_total . ,(:- (struct-atomic-ref ws-steal-pool p stat-chunks acquire) :fixnum))
      (steals_total . ,(:- (struct-atomic-ref ws-steal-pool p stat-steals acquire) :fixnum))
      (overflow_chunks_total . ,(:- (struct-atomic-ref ws-steal-pool p stat-overflows acquire) :fixnum))
      (teardown_faults_total . ,(:- (struct-atomic-ref ws-steal-pool p stat-teardown-faults acquire) :fixnum)))))

;; Borrow-fenced default work-stealing actor pool slot (inline MOP atomics + Completion):
;; drains every inflight sync and async wave to `inflight == 0` via `:std/sync/completion`
;; before closing any superseded pool (zero resize/shutdown UAF, zero double-close).
(defstruct %ws-lease-entry
  ((pool          : ws-steal-pool)
   (workers       : :fixnum)
   (drain-comp    : Completion)
   (closing-slot  :- :fixnum)
   (inflight-slot :- :fixnum)
   (closed-slot   :- :fixnum))
  final: #t)

(def (%ws-lease-add-inflight! (e : %ws-lease-entry) (d : :fixnum)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref %ws-lease-entry e inflight-slot acquire) :fixnum))
           (prev (:- (struct-atomic-cas! %ws-lease-entry e inflight-slot cur (fx+ cur d) acquire-release) :fixnum)))
      (if (fx= prev cur) cur (lp)))))

(def (%make-ws-lease-entry (workers : :fixnum)) => %ws-lease-entry
  (let ((w (fxmax 1 workers)))
    (make-%ws-lease-entry
      (create-ws-steal-pool w 256 16)
      w
      (make-completion 'ws-lease-drain)
      0 0 0)))

(def (%ws-lease-release! (ent : %ws-lease-entry)) => :void
  (using (e ent :- %ws-lease-entry)
    (let ((prev (%ws-lease-add-inflight! e -1)))
      (when (and (fx= prev 1)
                 (fx= (:- (struct-atomic-ref %ws-lease-entry e closing-slot acquire) :fixnum) 1))
        (completion-try-post! e.drain-comp #t))))
  (void))

(def (%ws-lease-drain-and-close! (ent : %ws-lease-entry)) => :void
  (using (e ent :- %ws-lease-entry)
    (struct-atomic-set! %ws-lease-entry e closing-slot 1 release)
    (when (fx= (:- (struct-atomic-ref %ws-lease-entry e inflight-slot acquire) :fixnum) 0)
      (completion-try-post! e.drain-comp #t))
    (completion-wait! e.drain-comp)
    (when (fx= (:- (struct-atomic-cas! %ws-lease-entry e closed-slot 0 1 acquire-release) :fixnum) 0)
      (ws-steal-pool-close! e.pool)))
  (void))

(def %default-ws-pool-mu (make-completion-fifo-gate 'kont-default-ws-pool))
(def %default-ws-entry-box (make-atomic-box #f))

(def (%acquire-default-ws-entry! (workers : :fixnum) (borrow? : :boolean))
  (let ((w (fxmax 1 workers))
        (retired #f))
    (let ((entry
           (with-completion-fifo-gate %default-ws-pool-mu
             (let ((cur (atomic-box-ref %default-ws-entry-box (memory-order acquire))))
               (if (and (%ws-lease-entry? cur)
                        (fx= (:- (struct-atomic-ref %ws-lease-entry (:- cur %ws-lease-entry) closing-slot acquire) :fixnum) 0)
                        (not (ws-steal-pool-closed? (%ws-lease-entry-pool (:- cur %ws-lease-entry))))
                        (fx>= (%ws-lease-entry-workers (:- cur %ws-lease-entry)) w))
                 (let ((e (:- cur %ws-lease-entry)))
                   (when borrow? (%ws-lease-add-inflight! e 1))
                   e)
                 (let ((fresh (%make-ws-lease-entry w)))
                   (when (%ws-lease-entry? cur)
                     (set! retired (:- cur %ws-lease-entry))
                     (struct-atomic-set! %ws-lease-entry (:- cur %ws-lease-entry) closing-slot 1 release))
                   (when borrow? (%ws-lease-add-inflight! fresh 1))
                   (atomic-box-set! %default-ws-entry-box fresh (memory-order release))
                   fresh))))))
      (when (%ws-lease-entry? retired)
        (%ws-lease-drain-and-close! (:- retired %ws-lease-entry)))
      (:- entry %ws-lease-entry))))

(def (ensure-default-ws-pool! (workers : :fixnum := 4)) => ws-steal-pool
  (:- (%ws-lease-entry-pool (%acquire-default-ws-entry! workers #f)) ws-steal-pool))

(def (with-default-ws-pool (workers : :fixnum) (proc : :procedure))
  (let ((ent (%acquire-default-ws-entry! workers #t)))
    (unwind-protect
      (proc (%ws-lease-entry-pool ent))
      (%ws-lease-release! ent))))

(def (default-ws-pool-for-each-range! (workers : :fixnum)
                                      (n : :fixnum)
                                      (worker-fn : :procedure)
                                      (chunk-size : :fixnum := 0))
  => :fixnum
  (:- (with-default-ws-pool workers
        (lambda (pool) (ws-pool-for-each-range! pool n worker-fn chunk-size)))
      :fixnum))

(def (default-ws-pool-submit-async! (workers : :fixnum)
                                    (n : :fixnum)
                                    (worker-fn : :procedure)
                                    (chunk-size : :fixnum := 0))
  => ws-async-handle
  (let ((ent (%acquire-default-ws-entry! workers #t)))
    (with-catch
      (lambda (e)
        (%ws-lease-release! ent)
        (raise e))
      (lambda ()
        (let* ((done-b (make-atomic-fxbox 0))
               (done-c (make-completion 'kont-ws-async-done))
               (th     (spawn-actor
                         (lambda ()
                           (unwind-protect
                             (ws-pool-for-each-range! (%ws-lease-entry-pool ent) n worker-fn chunk-size)
                             (begin
                               (atomic-fxbox-set! done-b 1 (memory-order release))
                               (completion-try-post! done-c #t)
                               (%ws-lease-release! ent))))
                         '() 'kont-ws-overlap #f)))
          (make-ws-async-handle th done-b done-c))))))

(def (default-ws-pool-active-workers) => :fixnum
  (let ((cur (atomic-box-ref %default-ws-entry-box (memory-order acquire))))
    (if (%ws-lease-entry? cur)
      (:- (%ws-lease-entry-workers (:- cur %ws-lease-entry)) :fixnum)
      0)))

(def (default-ws-pool-inflight) => :fixnum
  (let ((cur (atomic-box-ref %default-ws-entry-box (memory-order acquire))))
    (if (%ws-lease-entry? cur)
      (fxmax 0 (:- (struct-atomic-ref %ws-lease-entry (:- cur %ws-lease-entry) inflight-slot acquire) :fixnum))
      0)))

(def (shutdown-default-ws-pool!) => :void
  (let ((retired
         (with-completion-fifo-gate %default-ws-pool-mu
           (let ((cur (atomic-box-ref %default-ws-entry-box (memory-order acquire))))
             (atomic-box-set! %default-ws-entry-box #f (memory-order release))
             (when (%ws-lease-entry? cur)
               (struct-atomic-set! %ws-lease-entry (:- cur %ws-lease-entry) closing-slot 1 release))
             cur))))
    (when (%ws-lease-entry? retired)
      (%ws-lease-drain-and-close! (:- retired %ws-lease-entry))))
  (void))
