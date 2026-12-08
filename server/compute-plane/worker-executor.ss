;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Three-Lane POO-lowered AOT Scheme Concurrency & Delimited-Continuation
;;; Executor (`server/compute-plane/worker-executor.ss`, ADR-0059 Priority #1 Stage X-1):
;;;
;;;   Consolidates all Scheme concurrent execution behind ONE POO-governed facade
;;;   fed by compiled `concurrency-profile-desc` + `memory-envelope-desc`:
;;;
;;;   - Lane A (Persistent Zero-Alloc CPU Data-Parallel Pool):
;;;       Routes BPE tokenization, C4 Graph-KV compilation, cold/warm Byte-DFA
;;;       masking, 152k/248k parallel sampling, coalesced speculative verify,
;;;       Tier-3 SHA-256 disk IO, and verifiers through `server/compute-plane/worker-pool.ss`
;;;       using live POO-compiled cutoffs & worker counts (zero magic constants).
;;;   - Lane B (Unified Non-Blocking Async IO & Memory-Tiering Lane):
;;;       One structured `:std/sync/channel` + `:std/sync/completion` pool
;;;       (sized by `io-prefetch-lanes` in `1..4`, idempotent thread-joined
;;;       shutdown, zero `(thread-sleep!`) hosting HBM<->DRAM sliced offload/
;;;       restore (`kv-slice-worker.ss`), Tier-3 async disk jobs, and Stage X-2
;;;       `F_RDADVISE` / `MADV_DONTNEED` cold-layer prefetch/eviction jobs.
;;;   - Lane C (SRFI-226 Delimited-Continuation Cooperative Fiber Plane):
;;;       Built directly on `runtime/concurrency/control.ss` (`shift`/`reset`
;;;       prompts) + lock-free atomic 3-state one-shot guard (`0=pending`,
;;;       `1=resumed`, `2=aborted`), owning non-blocking wave yield/resume,
;;;       layer-slice suspend/resume, and 92% hard-watermark memory-pressure
;;;       fiber preemption cleanly in Scheme with zero C control-flow state.
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/server/compute-plane/worker-pool
        :tao3k/kontinuum/server/continuation-plane/effect-handlers)

(export (struct-out suspended-fiber)
        (struct-out kont-fiber-scheduler)
        suspended-fiber-state
        suspended-fiber-mode
        suspended-fiber-dirty?
        suspended-fiber-epoch
        suspended-fiber-live-cont
        smp-exec-install-policy!
        smp-exec-reset!
        smp-exec-policy
        smp-exec-memory-envelope
        smp-exec-policy-installed?
        smp-exec-pool-workers
        smp-exec-cutoff
        smp-exec-should-parallelize?
        smp-exec-kv-slice-slabs
        smp-exec-cont-vm-quanta
        smp-exec-preempt-on-hard?
        ;; Lane A: Persistent CPU Data-Parallel & Chase-Lev Work-Stealing Pool
        smp-exec-parallel-range!
        smp-exec-parallel-balanced!
        smp-exec-submit-overlap!
        smp-exec-await-overlap!
        ;; Lane B: Unified Non-Blocking Async IO & Memory-Tiering Lane
        smp-exec-io-register-handler!
        smp-exec-start-io-lanes!
        smp-exec-io-channel
        smp-exec-io-submit!
        smp-exec-shutdown-io-lanes!
        ;; Lane C: SRFI-226 Delimited-Continuation Cooperative Fiber & Effect Plane
        create-kont-fiber-scheduler
        smp-exec-run-fiber!
        smp-exec-fiber-yield!
        smp-exec-maybe-preempt-on-pressure!
        smp-exec-resume-fiber!
        smp-exec-abort-fiber!
        smp-exec-clone-fiber!
        smp-exec-invalidate-fiber!
        smp-exec-fiber-min-parked-epoch
        smp-exec-drain-mem-preempted!
        smp-exec-fiber-scheduler-suspended-count
        smp-exec-with-effect-handlers
        smp-exec-with-tail-effect-handlers
        smp-exec-perform-effect!
        smp-exec-resume-effect!
        smp-exec-record-lane-c-resume!
        smp-exec-tail-handler
        ;; Unified shutdown & telemetry
        smp-exec-shutdown!
        smp-exec-metrics)

;;; =========================================================================
;;; 1. Active POO-Compiled Policy & Lock-Free Counters
;;; =========================================================================

(def %exec-policy-box         (box +ref-concurrency-default+))
(def %exec-mem-env-box        (box +ref-mem-envelope-unbounded+))
(def %exec-policy-installed?  (box #f))
(def %exec-policy-gen         (make-fx-counter 0))

;; Lane A metrics
(def %exec-lane-a-parallel    (make-fx-counter 0))
(def %exec-lane-a-ws          (make-fx-counter 0))
(def %exec-lane-a-inline      (make-fx-counter 0))

;; Lane B state & metrics
(def %exec-io-mu              (make-mutex 'kont-smp-exec-io))
(def %exec-io-chan            #f)
(def %exec-io-threads         '())
(def %exec-io-lanes-active    (make-fx-counter 0))
(def %exec-io-handlers        (make-hash-table))
(def %exec-lane-b-submitted   (make-fx-counter 0))
(def %exec-lane-b-completed   (make-fx-counter 0))
(def %exec-lane-b-errors      (make-fx-counter 0))

;; Lane C metrics (aggregate across fiber schedulers)
(def %exec-lane-c-yields        (make-fx-counter 0))
(def %exec-lane-c-resumes       (make-fx-counter 0))
(def %exec-lane-c-preempts      (make-fx-counter 0))
(def %exec-lane-c-aborts        (make-fx-counter 0))
(def %exec-lane-c-clones        (make-fx-counter 0))
(def %exec-lane-c-invalidations (make-fx-counter 0))
(def %exec-lane-c-res-drops     (make-fx-counter 0))
(def %exec-lane-c-barriers      (make-fx-counter 0))

(def (smp-exec-install-policy! (conc : concurrency-profile-desc)
                               (mem : memory-envelope-desc := +ref-mem-envelope-unbounded+))
  => :void
  (set-box! %exec-policy-box conc)
  (set-box! %exec-mem-env-box mem)
  (set-box! %exec-policy-installed? #t)
  (fx-counter-add! %exec-policy-gen 1)
  (void))

(def (smp-exec-policy) => concurrency-profile-desc
  (:- (unbox %exec-policy-box) concurrency-profile-desc))

(def (smp-exec-memory-envelope) => memory-envelope-desc
  (:- (unbox %exec-mem-env-box) memory-envelope-desc))

(def (smp-exec-policy-installed?) => :boolean
  (if (unbox %exec-policy-installed?) #t #f))

(def (smp-exec-pool-workers) => :fixnum
  (using (p (smp-exec-policy) :- concurrency-profile-desc)
    p.pool-workers))

(def (smp-exec-cutoff (kind : :symbol)) => :fixnum
  (concurrency-policy-cutoff (smp-exec-policy) kind))

(def (smp-exec-should-parallelize? (kind : :symbol) (count : :fixnum)) => :boolean
  (concurrency-policy-should-parallelize? (smp-exec-policy) kind count))

(def (smp-exec-kv-slice-slabs) => :fixnum
  (using (p (smp-exec-policy) :- concurrency-profile-desc)
    p.kv-slice-slabs))

(def (smp-exec-cont-vm-quanta) => :fixnum
  (using (p (smp-exec-policy) :- concurrency-profile-desc)
    p.cont-vm-quanta-per-tick))

(def (smp-exec-preempt-on-hard?) => :boolean
  (using (e (smp-exec-memory-envelope) :- memory-envelope-desc)
    e.preempt-on-hard?))

;;; =========================================================================
;;; 2. Lane A: Persistent Zero-Alloc CPU Data-Parallel Pool
;;; =========================================================================

;;; Dispatches `[0, n)` across persistent `server/compute-plane/worker-pool.ss` when `n` meets
;;; the active POO cutoff for `kind` and `workers > 1`, or runs inline on lane 0
;;; with zero wakeup overhead when below cutoff.
;;; `worker-fn` signature: `(lambda (tid sbuf lo hi) ...)` (exact `smp-pool` ABI).
(def (smp-exec-parallel-range! (kind : :symbol)
                               (n : :fixnum)
                               (worker-fn : :procedure)
                               (min-override : :fixnum := -1)
                               (workers-override : :fixnum := -1))
  => :boolean
  (if (fx<= n 0)
    #f
    (let* ((pol     (smp-exec-policy))
           (eff-min (if (fx> min-override 0)
                      min-override
                      (concurrency-policy-cutoff pol kind)))
           (eff-w   (if (fx> workers-override 0)
                      workers-override
                      (concurrency-profile-desc-pool-workers pol))))
      (if (and (fx>= n eff-min) (fx> eff-w 1))
        (begin
          (fx-counter-add! %exec-lane-a-parallel 1)
          (smp-pool-for-each-range! (ensure-default-smp-pool! eff-w) n worker-fn)
          #t)
        (begin
          (fx-counter-add! %exec-lane-a-inline 1)
          (worker-fn 0 #f 0 n)
          #f)))))

;; Dynamic Chase-Lev `WSDeque` work-stealing dispatch for skewed CPU waves (cold DFA, BPE, verifier).
(def (smp-exec-parallel-balanced! (kind : :symbol) (n : :fixnum) (worker-fn : :procedure)
                                  (chunk-size : :fixnum := 0) (min-override : :fixnum := -1)
                                  (workers-override : :fixnum := -1))
  => :boolean
  (if (fx<= n 0)
    #f
    (let* ((pol     (smp-exec-policy))
           (eff-min (if (fx> min-override 0) min-override (concurrency-policy-cutoff pol kind)))
           (eff-w   (if (fx> workers-override 0) workers-override (concurrency-profile-desc-pool-workers pol))))
      (if (and (fx>= n eff-min) (fx> eff-w 1))
        (begin (fx-counter-add! %exec-lane-a-ws 1)
               (ws-pool-for-each-range! (ensure-default-ws-pool! eff-w) n worker-fn chunk-size) #t)
        (begin (fx-counter-add! %exec-lane-a-inline 1) (worker-fn 0 #f 0 n) #f)))))

(def (smp-exec-submit-overlap! (n : :fixnum) (worker-fn : :procedure)
                               (chunk-size : :fixnum := 0) (workers-override : :fixnum := -1))
  => ws-async-handle
  (let ((eff-w (if (fx> workers-override 0) workers-override (smp-exec-pool-workers))))
    (fx-counter-add! %exec-lane-a-ws 1)
    (ws-pool-submit-async! (ensure-default-ws-pool! (fxmax 1 eff-w)) n worker-fn chunk-size)))

(def (smp-exec-await-overlap! (h : ws-async-handle)) => :fixnum
  (ws-pool-await-async! h))

;;; =========================================================================
;;; 3. Lane B: Unified Non-Blocking Async IO & Memory-Tiering Lane
;;; =========================================================================

(def (smp-exec-io-register-handler! (tag : :symbol) (handler-fn : :procedure))
  => :void
  (mutex-lock! %exec-io-mu)
  (hash-put! %exec-io-handlers tag handler-fn)
  (mutex-unlock! %exec-io-mu)
  (void))

(def (%exec-io-dispatch-msg! msg) => :void
  (when (vector? msg)
    (let ((tag (vector-ref msg 0)))
      (cond
       ((eq? tag 'io-thunk)
        (let ((thunk (vector-ref msg 2))
              (comp  (vector-ref msg 3)))
          (with-catch
            (lambda (err)
              (fx-counter-add! %exec-lane-b-errors 1)
              (when (Completion? comp)
                (completion-post! comp (cons 'err err))))
            (lambda ()
              (let ((res (thunk)))
                (fx-counter-add! %exec-lane-b-completed 1)
                (when (Completion? comp)
                  (completion-post! comp (cons 'ok res))))))))
       ((symbol? tag)
        (let ((h (begin
                   (mutex-lock! %exec-io-mu)
                   (let ((fn (hash-get %exec-io-handlers tag)))
                     (mutex-unlock! %exec-io-mu)
                     fn))))
          (when (procedure? h)
            (with-catch
              (lambda (_err)
                (fx-counter-add! %exec-lane-b-errors 1))
              (lambda ()
                (h msg)
                (fx-counter-add! %exec-lane-b-completed 1)))))))))
  (void))

(def (smp-exec-start-io-lanes! (lanes-override : :fixnum := -1))
  => :fixnum
  (mutex-lock! %exec-io-mu)
  (with-catch
    (lambda (e)
      (mutex-unlock! %exec-io-mu)
      (raise e))
    (lambda ()
      (if %exec-io-chan
        (let ((cur (fx-counter-ref %exec-io-lanes-active)))
          (mutex-unlock! %exec-io-mu)
          cur)
        (let* ((pol-lanes (using (p (smp-exec-policy) :- concurrency-profile-desc) p.io-prefetch-lanes))
               (n-lanes   (fxmax 1 (fxmin 4 (if (fx> lanes-override 0) lanes-override pol-lanes))))
               (ch        (make-channel 256))
               (ths       '()))
          (set! %exec-io-chan ch)
          (let lp ((i 0))
            (when (fx< i n-lanes)
              (let ((th (make-thread
                          (lambda ()
                            (let wloop ()
                              (let ((msg (channel-get ch)))
                                (unless (or (eq? msg 'shutdown) (eof-object? msg))
                                  (%exec-io-dispatch-msg! msg)
                                  (wloop)))))
                          'kont-smp-exec-io-worker)))
                (thread-start! th)
                (set! ths (cons th ths)))
              (lp (fx+ i 1))))
          (set! %exec-io-threads (reverse ths))
          (fx-counter-set! %exec-io-lanes-active n-lanes)
          (mutex-unlock! %exec-io-mu)
          n-lanes)))))

(def (smp-exec-io-channel)
  %exec-io-chan)

(def (smp-exec-io-submit! (tag : :symbol) (thunk : :procedure) (comp-opt #f))
  (let* ((comp (if (Completion? comp-opt) comp-opt (make-completion)))
         (ch   (or %exec-io-chan
                   (begin
                     (smp-exec-start-io-lanes!)
                     %exec-io-chan))))
    (fx-counter-add! %exec-lane-b-submitted 1)
    (channel-put ch (vector 'io-thunk tag thunk comp))
    comp))

(def (smp-exec-shutdown-io-lanes!) => :void
  (let ((ch #f)
        (ths '()))
    (mutex-lock! %exec-io-mu)
    (when %exec-io-chan
      (set! ch %exec-io-chan)
      (set! ths %exec-io-threads)
      (set! %exec-io-chan #f)
      (set! %exec-io-threads '())
      (fx-counter-set! %exec-io-lanes-active 0))
    (mutex-unlock! %exec-io-mu)
    (when ch
      (for-each (lambda (_th) (channel-put ch 'shutdown)) ths)
      (for-each (lambda (th)
                  (with-catch void (lambda () (thread-join! th))))
                ths)
      (with-catch void (lambda () (channel-close ch)))))
  (void))

;;; =========================================================================
;;; 4. Lane C: SRFI-226 Delimited-Continuation Cooperative Fiber Plane
;;; =========================================================================

;; Unified 60-bit inline atomic fiber header:
;;   `state:2 | mode:1 | dirty:1 | gen:12 | epoch:44` (zero extra heap boxes!).
(def +FIBER-PENDING+ +CONT-STATE-PENDING+)
(def +FIBER-RESUMED+ +CONT-STATE-RESUMED+)
(def +FIBER-ABORTED+ +CONT-STATE-ABORTED+)
(def +FIBER-CLONING+ +CONT-STATE-CLONING+)

(defstruct suspended-fiber
  ((id        : :fixnum)
   (priority  : :fixnum)
   (reason    : :symbol)
   payload
   header
   cont
   promote
   (resources : :list)
   (demand    : frame-demand-descriptor))
  final: #t
  id: tao3k/kontinuum#suspended-fiber)

(def (suspended-fiber-header-word (f : suspended-fiber)) => :fixnum
  (:- (struct-atomic-ref suspended-fiber f header acquire) :fixnum))

(def (suspended-fiber-state (f : suspended-fiber)) => :fixnum
  (cont-word-state (suspended-fiber-header-word f)))

(def (suspended-fiber-mode (f : suspended-fiber)) => :symbol
  (if (fx= (cont-word-mode (suspended-fiber-header-word f)) +CONT-MODE-MULTI-SHOT+)
    'multi-shot
    'one-shot))

(def (suspended-fiber-dirty? (f : suspended-fiber)) => :boolean
  (cont-word-dirty? (suspended-fiber-header-word f)))

(def (suspended-fiber-epoch (f : suspended-fiber)) => :fixnum
  (cont-word-epoch (suspended-fiber-header-word f)))

(def (suspended-fiber-live-cont (f : suspended-fiber))
  (struct-atomic-ref suspended-fiber f cont acquire))

(defstruct kont-fiber-scheduler
  (prompt-token
   mu
   next-id
   (queues        :~ hash-table?))
  final: #t
  id: tao3k/kontinuum#kont-fiber-scheduler)

(def (create-kont-fiber-scheduler (name : :symbol := 'kont-wave-prompt))
  => kont-fiber-scheduler
  (make-kont-fiber-scheduler
    (make-prompt-token name)
    (make-mutex 'kont-fiber-sched)
    (make-fx-counter 1)
    (make-hash-table-eq)))

;; Declarative O(1) reason->queue storage (zero hardcoded `if (eq? reason 'mem-pressure)`).
(def (%enqueue-suspended-fiber! (sched : kont-fiber-scheduler) (f : suspended-fiber))
  => :void
  (using ((sc sched :- kont-fiber-scheduler)
          (fb f :- suspended-fiber))
    (mutex-lock! sc.mu)
    (let ((cur (or (hash-get sc.queues fb.reason) '())))
      (hash-put! sc.queues fb.reason (append cur (list f))))
    (mutex-unlock! sc.mu))
  (void))

(def (%remove-suspended-fiber! (sched : kont-fiber-scheduler) (f : suspended-fiber))
  => :void
  (using ((sc sched :- kont-fiber-scheduler)
          (fb f :- suspended-fiber))
    (mutex-lock! sc.mu)
    (let ((cur (hash-get sc.queues fb.reason)))
      (when (pair? cur)
        (hash-put! sc.queues fb.reason (filter (lambda (x) (not (eq? x f))) cur))))
    (mutex-unlock! sc.mu))
  (void))

(def (smp-exec-fiber-scheduler-suspended-count (sched : kont-fiber-scheduler))
  => :fixnum
  (using (sc sched :- kont-fiber-scheduler)
    (mutex-lock! sc.mu)
    (let ((n 0))
      (hash-for-each (lambda (_k q) (set! n (fx+ n (length q)))) sc.queues)
      (mutex-unlock! sc.mu)
      n)))

(def (%eval-inside-wave-prompt (sched : kont-fiber-scheduler) (priority : :fixnum) (thunk : :procedure))
  (using (sc sched :- kont-fiber-scheduler)
    (let ((outcome
           (call-with-control-prompt
             sc.prompt-token
             (lambda ()
               (with-commit-barrier-sentinel
                 sc.prompt-token
                 (lambda ()
                   (with-resource-sentinel
                     sc.prompt-token
                     (lambda ()
                       (with-demand-sentinel
                         sc.prompt-token
                         (lambda () (cons 'done (thunk)))))))))
             (lambda (yield-vec)
               (let* ((reason     (:- (vector-ref yield-vec 0) :symbol))
                      (payload    (vector-ref yield-vec 1))
                      (k          (:- (vector-ref yield-vec 2) :procedure))
                      (promote-fn (vector-ref yield-vec 3))
                      (resources  (:- (vector-ref yield-vec 4) :list))
                      (demand     (:- (vector-ref yield-vec 5) frame-demand-descriptor))
                      (cap-ep     (:- (vector-ref yield-vec 6) :fixnum))
                      (fid        (fx-counter-add! sc.next-id 1))
                      (hdr        (cont-word-pack +FIBER-PENDING+ +CONT-MODE-ONE-SHOT+ #f 0 cap-ep))
                      (fb         (make-suspended-fiber
                                    fid priority reason payload hdr k promote-fn resources demand)))
                 (fx-counter-add! %exec-lane-c-yields 1)
                 (when (eq? reason 'mem-pressure)
                   (fx-counter-add! %exec-lane-c-preempts 1))
                 (%enqueue-suspended-fiber! sched fb)
                 (cons 'suspended fb))))))
      (values (car outcome) (cdr outcome)))))

;;; Run `thunk` as a SRFI-226 delimited fiber inside `sched`'s wave prompt.
;;; Returns `(values 'done result)` or `(values 'suspended suspended-fiber)`.
(def (smp-exec-run-fiber! (sched : kont-fiber-scheduler)
                          (priority : :fixnum)
                          (thunk : :procedure))
  (%eval-inside-wave-prompt sched priority thunk))

;;; Yield the currently executing fiber to `sched` via native one-shot
;;; `shift-one-shot-to-control-prompt` (commit-barrier guarded; snapshots affine
;;; resources, `frame-demand-descriptor`, and 44-bit QSBR epoch).
(def (smp-exec-fiber-yield! (sched : kont-fiber-scheduler) (reason : :symbol) payload)
  (using (sc sched :- kont-fiber-scheduler)
    (let ((crossed (find-crossed-commit-barrier sc.prompt-token)))
      (when crossed
        (fx-counter-add! %exec-lane-c-barriers 1)
        (raise (make-commit-barrier-error (:- crossed :symbol) 'fiber-yield reason))))
    (let* ((cap-ep    (current-continuation-epoch))
           (resources (capture-continuation-resources sc.prompt-token))
           (demand    (capture-frame-demand-descriptor sc.prompt-token resources)))
      (shift-one-shot-to-control-prompt
        sc.prompt-token
        (lambda (k promote-fn)
          (vector reason payload k promote-fn resources demand cap-ep))))))

;;; Declarative Lane C Algebraic Effect boundary (`with-effect-handlers`)
;;; with integrated Lane C yield/resume telemetry.
(def (smp-exec-with-effect-handlers (handler-table :~ hash-table?)
                                    (thunk : :procedure)
                                    (prompt-name : :symbol := 'kont-lane-c-effect))
  (with-effect-handlers handler-table thunk prompt-name))

;;; Zero-scan static `'tail` Lane C algebraic effect boundary for pre-certified
;;; all-tail handler tables (skips runtime `%table-dispatch-kind` hash iteration).
(def (smp-exec-with-tail-effect-handlers (handler-table :~ hash-table?)
                                         (thunk : :procedure)
                                         (prompt-name : :symbol := 'kont-lane-c-effect))
  (with-effect-handlers/kind 'tail handler-table thunk prompt-name #t))

(def (smp-exec-record-lane-c-resume!) => :void
  (fx-counter-add! %exec-lane-c-resumes 1)
  (void))

(def (smp-exec-perform-effect! (tag : :symbol) payload)
  (fx-counter-add! %exec-lane-c-yields 1)
  (when (eq? tag 'mem-pressure)
    (fx-counter-add! %exec-lane-c-preempts 1))
  (perform! tag payload))

(def (smp-exec-resume-effect! (ek : effect-continuation) val)
  (fx-counter-add! %exec-lane-c-resumes 1)
  (resume-effect-k! ek val))

(def (smp-exec-tail-handler (fn : :procedure)) => tail-effect-handler
  (make-tail-effect-handler
    (lambda (payload)
      (let ((res (fn payload)))
        (fx-counter-add! %exec-lane-c-resumes 1)
        res))))

;;; Declarative POO-governed 92% hard-watermark memory-pressure preemption gate.
;;; Performs the `'mem-pressure` algebraic effect when an enclosing handler is
;;; installed, or yields directly to `sched` for standalone fiber callers.
(def (smp-exec-maybe-preempt-on-pressure! (sched : kont-fiber-scheduler)
                                          (pressure-level : :fixnum)
                                          (priority : :fixnum))
  (if (and (smp-exec-preempt-on-hard?)
           (fx>= pressure-level 2)
           (fx<= priority 0))
    (if (effect-handler-installed? 'mem-pressure)
      (smp-exec-perform-effect! 'mem-pressure pressure-level)
      (smp-exec-fiber-yield! sched 'mem-pressure pressure-level))
    'continued))

(def (%claim-fiber-header! (fb : suspended-fiber) (target : :fixnum) (require-clean? : :boolean))
  (let lp ()
    (let* ((cur (suspended-fiber-header-word fb))
           (st  (cont-word-state cur)))
      (cond
       ((fx= st +FIBER-CLONING+)
        (thread-yield!)
        (lp))
       ((not (fx= st +FIBER-PENDING+))
        (values 'already-settled cur))
       ((and require-clean? (cont-word-dirty? cur))
        (values 'invalidated cur))
       (else
        (let* ((des  (cont-word-with-state cur target))
               (prev (:- (struct-atomic-cas! suspended-fiber fb header cur des acquire-release)
                         :fixnum)))
          (if (fx= prev cur)
            (values 'ok des)
            (lp))))))))

;;; Atomically invalidate a parked fiber (`dirty = 1, gen + 1`) via 60-bit CAS.
(def (smp-exec-invalidate-fiber! (fiber : suspended-fiber)) => :boolean
  (let lp ()
    => :boolean
    (let* ((cur (suspended-fiber-header-word fiber))
           (st  (cont-word-state cur)))
      (cond
       ((fx= st +FIBER-CLONING+)
        (thread-yield!)
        (lp))
       ((not (fx= st +FIBER-PENDING+)) #f)
       ((cont-word-dirty? cur) #t)
       (else
        (let* ((des  (cont-word-mark-dirty cur))
               (prev (:- (struct-atomic-cas! suspended-fiber fiber header cur des acquire-release)
                         :fixnum)))
          (if (fx= prev cur)
            (begin
              (fx-counter-add! %exec-lane-c-invalidations 1)
              #t)
            (lp))))))))

;;; Atomically claim clean fiber (`PENDING & dirty=0 -> RESUMED`), immediately
;;; clear inline GC root slots (`cont` / `promote` -> `#f`), and resume with `val`.
;;; Fail-closed: returns `(values 'invalidated #f)` or `(values 'already-settled #f)`.
(def (smp-exec-resume-fiber! (sched : kont-fiber-scheduler)
                             (fiber : suspended-fiber)
                             val)
  (let-values (((status _w) (%claim-fiber-header! fiber +FIBER-RESUMED+ #t)))
    (cond
     ((eq? status 'ok)
      (let ((proc (:- (struct-atomic-swap! suspended-fiber fiber cont #f acquire-release)
                      :procedure)))
        (struct-atomic-set! suspended-fiber fiber promote #f release)
        (%remove-suspended-fiber! sched fiber)
        (fx-counter-add! %exec-lane-c-resumes 1)
        (let ((outcome (proc val)))
          (values (car outcome) (cdr outcome)))))
     ((eq? status 'invalidated)
      (values 'invalidated #f))
     (else
      (values 'already-settled #f)))))

;;; Atomically abort a pending fiber (`PENDING -> ABORTED`, clean or dirty),
;;; clear inline GC roots, and drop all owned affine resources in LIFO order!
(def (smp-exec-abort-fiber! (sched : kont-fiber-scheduler) (fiber : suspended-fiber))
  => :boolean
  (let-values (((status _w) (%claim-fiber-header! fiber +FIBER-ABORTED+ #f)))
    (if (eq? status 'ok)
      (begin
        (struct-atomic-set! suspended-fiber fiber cont #f release)
        (struct-atomic-set! suspended-fiber fiber promote #f release)
        (%remove-suspended-fiber! sched fiber)
        (fx-counter-add! %exec-lane-c-aborts 1)
        (let ((rs (suspended-fiber-resources fiber)))
          (when (pair? rs)
            (let ((nd (drop-continuation-resources! rs)))
              (fx-counter-add! %exec-lane-c-res-drops nd))))
        #t)
      #f)))

;;; Linearizable COW multi-shot clone of a parked fiber (`clone-before-promote`,
;;; fails closed with `continuation-clone-error` if any resource has `clone-fn = #f`).
(def (smp-exec-clone-fiber! (sched : kont-fiber-scheduler) (fiber : suspended-fiber))
  (let-values (((status locked-w) (%claim-fiber-header! fiber +FIBER-CLONING+ #t)))
    (cond
     ((eq? status 'invalidated) 'invalidated)
     ((not (eq? status 'ok)) 'already-settled)
     (else
      (let* ((lw (:- locked-w :fixnum))
             (orig-mode (cont-word-mode lw))
             (orig-ep   (cont-word-epoch lw))
             (rs        (suspended-fiber-resources fiber))
             (dem       (suspended-fiber-demand fiber))
             (cloned-rs? #f)
             (prev-eh    (current-exception-handler)))
        (with-exception-handler
          (lambda (e)
            (with-exception-handler prev-eh
              (lambda ()
                (when cloned-rs?
                  (with-catch void (lambda () (drop-continuation-resources! rs))))
                (struct-atomic-fx-set! suspended-fiber fiber header
                                       (cont-word-promote-pending lw orig-mode)
                                       release)))
            (prev-eh e))
          (lambda ()
            (when (pair? rs)
              (clone-continuation-resources! rs)
              (set! cloned-rs? #t))
            (let ((promote-fn (struct-atomic-ref suspended-fiber fiber promote acquire))
                  (proc       (:- (struct-atomic-ref suspended-fiber fiber cont acquire)
                                  :procedure)))
              (when (procedure? promote-fn)
                (promote-fn)
                (struct-atomic-set! suspended-fiber fiber promote #f release))
              (using ((sc sched :- kont-fiber-scheduler)
                      (fb fiber :- suspended-fiber))
                (let* ((fid (fx-counter-add! sc.next-id 1))
                       (hdr (cont-word-pack +FIBER-PENDING+ +CONT-MODE-MULTI-SHOT+ #f 0 orig-ep))
                       (dup (make-suspended-fiber
                              fid fb.priority fb.reason fb.payload hdr proc #f rs dem)))
                  (%enqueue-suspended-fiber! sched dup)
                  (fx-counter-add! %exec-lane-c-clones 1)
                  (struct-atomic-fx-set! suspended-fiber fiber header
                                         (cont-word-promote-pending lw +CONT-MODE-MULTI-SHOT+)
                                         release)
                  dup))))))))))

;;; Exact minimum pinned 44-bit QSBR epoch across all live parked fibers in `sched`
;;; (`#f` when no fibers are live). Feeds `qsbr-tri-domain-reclaimable?` (`C5 x C6`).
(def (smp-exec-fiber-min-parked-epoch (sched : kont-fiber-scheduler))
  (using (sc sched :- kont-fiber-scheduler)
    (mutex-lock! sc.mu)
    (let ((mn #f))
      (hash-for-each
        (lambda (_k q)
          (for-each
            (lambda (item)
              (let* ((fb (:- item suspended-fiber))
                     (st (suspended-fiber-state fb)))
                (when (or (fx= st +FIBER-PENDING+) (fx= st +FIBER-CLONING+))
                  (let ((ep (suspended-fiber-epoch fb)))
                    (set! mn (if mn (fxmin (:- mn :fixnum) ep) ep))))))
            (:- q :list)))
        sc.queues)
      (mutex-unlock! sc.mu)
      mn)))

(def (%insert-fiber-by-priority (f : suspended-fiber) (xs : :list)) => :list
  (cond
    ((null? xs) (list f))
    ((using ((fa f :- suspended-fiber)
             (fb (car xs) :- suspended-fiber))
       (fx> fa.priority fb.priority))
     (cons f xs))
    (else (cons (car xs) (%insert-fiber-by-priority f (cdr xs))))))

(def (%sort-fibers-by-priority (xs : :list)) => :list
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      acc
      (lp (cdr rest) (%insert-fiber-by-priority (car rest) acc)))))

;;; When `pressure-level < 2` (below hard 92% watermark), resume up to `max-resume`
;;; memory-preempted fibers in highest-priority-first order.
;;; Returns `(values resumed-count outcomes-list)`.
(def (smp-exec-drain-mem-preempted! (sched : kont-fiber-scheduler)
                                    (pressure-level : :fixnum)
                                    (max-resume : :fixnum := 16))
  (if (or (fx>= pressure-level 2) (fx<= max-resume 0))
    (values 0 '())
    (using (sc sched :- kont-fiber-scheduler)
      (let ((batch
             (begin
               (mutex-lock! sc.mu)
               (let* ((sorted (%sort-fibers-by-priority (or (hash-get sc.queues 'mem-pressure) '())))
                      (n      (fxmin max-resume (length sorted))))
                 (let lp ((i 0) (rest sorted) (take '()))
                   (if (or (fx>= i n) (null? rest))
                     (begin
                       (hash-put! sc.queues 'mem-pressure rest)
                       (mutex-unlock! sc.mu)
                       (reverse take))
                     (lp (fx+ i 1) (cdr rest) (cons (car rest) take))))))))
        (let rlp ((xs batch) (cnt 0) (outs '()))
          (if (null? xs)
            (values cnt (reverse outs))
            (let ((fb (car xs)))
              (let-values (((st res) (smp-exec-resume-fiber! sched fb 'pressure-cleared)))
                (rlp (cdr xs)
                     (if (eq? st 'already-settled) cnt (fx+ cnt 1))
                     (cons (list fb st res) outs))))))))))

;;; =========================================================================
;;; 5. Unified Shutdown, Reset & Telemetry
;;; =========================================================================

(def (smp-exec-shutdown!) => :void
  (smp-exec-shutdown-io-lanes!)
  (shutdown-default-smp-pool!)
  (shutdown-default-ws-pool!)
  (void))

(def (smp-exec-reset!) => :void
  (smp-exec-shutdown-io-lanes!)
  (set-box! %exec-policy-box +ref-concurrency-default+)
  (set-box! %exec-mem-env-box +ref-mem-envelope-unbounded+)
  (set-box! %exec-policy-installed? #f)
  (fx-counter-set! %exec-policy-gen 0)
  (fx-counter-set! %exec-lane-a-parallel 0)
  (fx-counter-set! %exec-lane-a-ws 0)
  (fx-counter-set! %exec-lane-a-inline 0)
  (fx-counter-set! %exec-lane-b-submitted 0)
  (fx-counter-set! %exec-lane-b-completed 0)
  (fx-counter-set! %exec-lane-b-errors 0)
  (fx-counter-set! %exec-lane-c-yields 0)
  (fx-counter-set! %exec-lane-c-resumes 0)
  (fx-counter-set! %exec-lane-c-preempts 0)
  (fx-counter-set! %exec-lane-c-aborts 0)
  (fx-counter-set! %exec-lane-c-clones 0)
  (fx-counter-set! %exec-lane-c-invalidations 0)
  (fx-counter-set! %exec-lane-c-res-drops 0)
  (fx-counter-set! %exec-lane-c-barriers 0)
  (reset-effect-handler-metrics!)
  (void))

(def (smp-exec-metrics)
  (let ((pol (smp-exec-policy))
        (mem (smp-exec-memory-envelope)))
    (using ((p pol :- concurrency-profile-desc)
            (e mem :- memory-envelope-desc))
      (hash ("policy_installed" (smp-exec-policy-installed?))
            ("policy_id" (symbol->string p.id))
            ("policy_generation" (fx-counter-ref %exec-policy-gen))
            ("control_runtime" (symbol->string (control-runtime-kind)))
            ("pool_workers" p.pool-workers)
            ("pool_scratch_cap" p.pool-scratch-cap)
            ("min_batch_tokenize" p.min-batch-tokenize)
            ("min_batch_c4_compile" p.min-batch-c4-compile)
            ("min_batch_cold_dfa" p.min-batch-cold-dfa)
            ("min_batch_warm_dfa" p.min-batch-warm-dfa)
            ("min_batch_sample" p.min-batch-sample)
            ("min_batch_spec_verify" p.min-batch-spec-verify)
            ("kv_slice_slabs" p.kv-slice-slabs)
            ("io_prefetch_lanes_configured" p.io-prefetch-lanes)
            ("io_prefetch_lanes_active" (fx-counter-ref %exec-io-lanes-active))
            ("cont_vm_quanta_per_tick" p.cont-vm-quanta-per-tick)
            ("preempt_on_hard" e.preempt-on-hard?)
            ("rolling_cold_layers" e.rolling-cold-layers)
            ("lane_a_parallel_waves" (fx-counter-ref %exec-lane-a-parallel))
            ("lane_a_ws_waves" (fx-counter-ref %exec-lane-a-ws))
            ("lane_a_inline_waves" (fx-counter-ref %exec-lane-a-inline))
            ("lane_b_submitted" (fx-counter-ref %exec-lane-b-submitted))
            ("lane_b_completed" (fx-counter-ref %exec-lane-b-completed))
            ("lane_b_errors" (fx-counter-ref %exec-lane-b-errors))
            ("lane_c_yields" (fx-counter-ref %exec-lane-c-yields))
            ("lane_c_resumes" (fx-counter-ref %exec-lane-c-resumes))
            ("lane_c_mem_preemptions" (fx-counter-ref %exec-lane-c-preempts))
            ("lane_c_aborts" (fx-counter-ref %exec-lane-c-aborts))
            ("lane_c_clones" (fx-counter-ref %exec-lane-c-clones))
            ("lane_c_invalidations" (fx-counter-ref %exec-lane-c-invalidations))
            ("lane_c_resource_drops" (fx-counter-ref %exec-lane-c-res-drops))
            ("lane_c_barrier_rejections" (fx-counter-ref %exec-lane-c-barriers))
            ("effect_handlers" (effect-handler-metrics))))))
