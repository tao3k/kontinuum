;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Three-Lane POO-lowered AOT Scheme Concurrency & Delimited-Continuation
;;; Executor (`server/smp-executor.ss`, ADR-0059 Priority #1 Stage X-1):
;;;
;;;   Consolidates all Scheme concurrent execution behind ONE POO-governed facade
;;;   fed by compiled `concurrency-profile-desc` + `memory-envelope-desc`:
;;;
;;;   - Lane A (Persistent Zero-Alloc CPU Data-Parallel Pool):
;;;       Routes BPE tokenization, C4 Graph-KV compilation, cold/warm Byte-DFA
;;;       masking, 152k/248k parallel sampling, coalesced speculative verify,
;;;       Tier-3 SHA-256 disk IO, and verifiers through `server/smp-pool.ss`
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

(import :std/sync/channel
        :std/sync/completion
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/profiles/inference-profiles/concurrency-core
        :tao3k/kontinuum/server/smp-pool
        :tao3k/kontinuum/server/effect-handlers)

(export (struct-out suspended-fiber)
        (struct-out kont-fiber-scheduler)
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
        ;; Lane A: Persistent CPU Data-Parallel Pool
        smp-exec-parallel-range!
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
        smp-exec-drain-mem-preempted!
        smp-exec-fiber-scheduler-suspended-count
        smp-exec-with-effect-handlers
        smp-exec-perform-effect!
        smp-exec-resume-effect!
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
(def %exec-lane-c-yields      (make-fx-counter 0))
(def %exec-lane-c-resumes     (make-fx-counter 0))
(def %exec-lane-c-preempts    (make-fx-counter 0))
(def %exec-lane-c-aborts      (make-fx-counter 0))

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

;;; Dispatches `[0, n)` across persistent `server/smp-pool.ss` when `n` meets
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

;; Lock-free 3-state one-shot guard: 0=pending, 1=resumed, 2=aborted.
(def +FIBER-PENDING+ 0)
(def +FIBER-RESUMED+ 1)
(def +FIBER-ABORTED+ 2)

(defstruct suspended-fiber
  ((id       : :fixnum)
   (priority : :fixnum)
   (reason   : :symbol)
   payload
   guard
   (cont     : :procedure))
  final: #t
  id: tao3k/kontinuum#suspended-fiber)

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
             (lambda () (cons 'done (thunk)))
             (lambda (yield-vec)
               (let* ((reason  (:- (vector-ref yield-vec 0) :symbol))
                      (payload (vector-ref yield-vec 1))
                      (k       (:- (vector-ref yield-vec 2) :procedure))
                      (fid     (fx-counter-add! sc.next-id 1))
                      (fb      (suspended-fiber
                                 fid priority reason payload
                                 (make-fx-counter +FIBER-PENDING+) k)))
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

;;; Yield the currently executing fiber to `sched` via SRFI-226 `shift-to-control-prompt`.
;;; Resuming the returned `suspended-fiber` with `val` returns `val` right here.
(def (smp-exec-fiber-yield! (sched : kont-fiber-scheduler) (reason : :symbol) payload)
  (using (sc sched :- kont-fiber-scheduler)
    (shift-to-control-prompt
      sc.prompt-token
      (lambda (k)
        (vector reason payload k)))))

;;; Declarative Lane C Algebraic Effect boundary (`with-effect-handlers`)
;;; with integrated Lane C yield/resume telemetry.
(def (smp-exec-with-effect-handlers (handler-table :~ hash-table?)
                                    (thunk : :procedure)
                                    (prompt-name : :symbol := 'kont-lane-c-effect))
  (with-effect-handlers handler-table thunk prompt-name))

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

;;; Atomically claim one-shot guard (`0 -> 1`) and resume `fiber` with `val`.
;;; Fail-closed: returns `(values 'already-settled #f)` if already resumed/aborted.
;;; Note: `shift-to-control-prompt` already re-installs `sc.prompt-token` + handler
;;; around the resumed delimited continuation, so `(fb.cont val)` directly returns
;;; `(cons 'done result)` or `(cons 'suspended next-fiber)`.
(def (smp-exec-resume-fiber! (sched : kont-fiber-scheduler)
                             (fiber : suspended-fiber)
                             val)
  (using (fb fiber :- suspended-fiber)
    (let ((prev (fx-counter-cas! fb.guard +FIBER-PENDING+ +FIBER-RESUMED+)))
      (if (not (fx= prev +FIBER-PENDING+))
        (values 'already-settled #f)
        (begin
          (%remove-suspended-fiber! sched fiber)
          (fx-counter-add! %exec-lane-c-resumes 1)
          (let ((outcome (fb.cont val)))
            (values (car outcome) (cdr outcome))))))))

;;; Atomically abort a pending suspended fiber (`0 -> 2`), preventing late resume.
(def (smp-exec-abort-fiber! (sched : kont-fiber-scheduler) (fiber : suspended-fiber))
  => :boolean
  (using (fb fiber :- suspended-fiber)
    (let ((prev (fx-counter-cas! fb.guard +FIBER-PENDING+ +FIBER-ABORTED+)))
      (if (fx= prev +FIBER-PENDING+)
        (begin
          (%remove-suspended-fiber! sched fiber)
          (fx-counter-add! %exec-lane-c-aborts 1)
          #t)
        #f))))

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
  (void))

(def (smp-exec-reset!) => :void
  (smp-exec-shutdown-io-lanes!)
  (set-box! %exec-policy-box +ref-concurrency-default+)
  (set-box! %exec-mem-env-box +ref-mem-envelope-unbounded+)
  (set-box! %exec-policy-installed? #f)
  (fx-counter-set! %exec-policy-gen 0)
  (fx-counter-set! %exec-lane-a-parallel 0)
  (fx-counter-set! %exec-lane-a-inline 0)
  (fx-counter-set! %exec-lane-b-submitted 0)
  (fx-counter-set! %exec-lane-b-completed 0)
  (fx-counter-set! %exec-lane-b-errors 0)
  (fx-counter-set! %exec-lane-c-yields 0)
  (fx-counter-set! %exec-lane-c-resumes 0)
  (fx-counter-set! %exec-lane-c-preempts 0)
  (fx-counter-set! %exec-lane-c-aborts 0)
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
            ("lane_a_inline_waves" (fx-counter-ref %exec-lane-a-inline))
            ("lane_b_submitted" (fx-counter-ref %exec-lane-b-submitted))
            ("lane_b_completed" (fx-counter-ref %exec-lane-b-completed))
            ("lane_b_errors" (fx-counter-ref %exec-lane-b-errors))
            ("lane_c_yields" (fx-counter-ref %exec-lane-c-yields))
            ("lane_c_resumes" (fx-counter-ref %exec-lane-c-resumes))
            ("lane_c_mem_preemptions" (fx-counter-ref %exec-lane-c-preempts))
            ("lane_c_aborts" (fx-counter-ref %exec-lane-c-aborts))
            ("effect_handlers" (effect-handler-metrics))))))
