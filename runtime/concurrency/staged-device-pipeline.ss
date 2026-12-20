;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain-Agnostic Two-Stage Parallel-Prepare || Exclusive-Device Pipeline
;;; (`runtime/concurrency/staged-device-pipeline.ss`).
;;;
;;; Actor Core Primitive (Native Scheme Pillar 2):
;;;   Reuses the persistent borrow-fenced Chase-Lev `WSDeque` Actor Pool
;;;   (`runtime/concurrency/ws-steal-pool.ss`) to separate CPU-parallelizable
;;;   preparation (lowering, CST audit, Metal/NPU PSO compile, expert decode/
;;;   prefetch) from an uncontended exclusive single-lane hardware actuator
;;;   consumer (GPU/NPU timing, exclusive command-buffer submission):
;;;
;;;   1. Stage 1 (`N` Chase-Lev `WSDeque` Actors via `default-ws-pool-submit-async!`):
;;;      Executes `(prepare-fn item)` concurrently across `N` workers with
;;;      automatic work-stealing, publishing each prepared handle into its
;;;      pre-allocated `:std/sync/atomic` box via `(memory-order release)`.
;;;   2. Stage 2 (`1` Exclusive Device Consumer on caller thread):
;;;      Runs an out-of-order ready-scan polling `prep-boxes[0..k-1]` via
;;;      `(memory-order acquire)` (calling `host-thread-yield!` when idle),
;;;      consuming whichever item finishes preparing first with guaranteed
;;;      `max_concurrent_device <= 1` (zero cross-worker GPU bandwidth contention)
;;;      while preserving canonical `0..k-1` output vector ordering.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `make-mutex`, ZERO `thread-sleep!`,
;;; ZERO `Any`, ZERO domain imports (`reasoning/`, `kernel/`).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ object? force-object)
        (only-in :tao3k/kontinuum/std/ops/clock now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law actor-staging-worker-fanout)
        "ws-steal-pool.ss"
        "features/actor-continuation-lane/lane.ss")

(export
  (struct-out staged-pipeline-receipt)
  (struct-out cooperative-wave-mux-receipt)
  StagedDevicePipeline.
  run-staged-device-pipeline!
  run-parallel-ws-items!
  run-cooperative-actor-wave-mux!
  staged-device-pipeline-sealed?)

(defstruct staged-pipeline-receipt
  ((count                 : :fixnum)
   (workers-used          : :fixnum)
   (execution-mode        : :symbol)
   (wall-ms               : :flonum)
   (sum-prepare-ms        : :flonum)
   (sum-execute-ms        : :flonum)
   (parallel-speedup      : :flonum)
   (max-concurrent-device : :fixnum)
   (results               : :vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#staged-pipeline-receipt)

(def (%items->vector items) => :vector
  (cond
    ((vector? items) (:- items :vector))
    ((list? items)   (list->vector items))
    (else
     (error "staged-device-pipeline: expected list or vector" items)
     (vector))))

(def (%record-peak-atomic! (peak-b : :t) (cur : :fixnum)) => :void
  (let lp ()
    (let ((pk (:- (atomic-fxbox-ref peak-b (memory-order acquire)) :fixnum)))
      (when (fx> cur pk)
        (unless (fx= (:- (atomic-fxbox-compare-and-swap! peak-b pk cur (memory-order acquire-release)) :fixnum) pk)
          (lp)))))
  (void))

;; Dimensionless worker fan-out obeying Tier-1 `actor-staging-dispatch-law` (`CE-9`):
;; when `max-workers <= 0`, resolves adaptively from live `(##current-vm-processor-count)`
;; with zero hardcoded core caps; otherwise clamps to `[1, min(k, max-workers)]`.
(def (%resolve-staged-workers (k : :fixnum) (max-workers : :fixnum)) => :fixnum
  (let* ((hprocs (fxmax 1 (##current-vm-processor-count)))
         (law-w  (actor-staging-worker-fanout k hprocs 1 #f)))
    (if (fx<= max-workers 0)
      (fxmax 1 law-w)
      (fxmax 1 (fxmin k max-workers)))))

;; Two-stage pipelined execution over the persistent Chase-Lev `WSDeque` Actor Pool:
;;   - `prepare-fn`: `(item idx) -> prepared-handle` (runs concurrently on `N` WS actors)
;;   - `execute-fn`: `(item idx prep-status prep-payload) -> result`
;;                   where `prep-status` is `'ok` or `'error` (runs exclusively on 1 lane)
(def (run-staged-device-pipeline! items
                                  (prepare-fn : :procedure)
                                  (execute-fn : :procedure)
                                  max-workers: (max-workers : :fixnum := 0))
  => staged-pipeline-receipt
  (let* ((item-vec (%items->vector items))
         (k        (vector-length item-vec))
         (t0       (now-s)))
    (if (fx= k 0)
      (make-staged-pipeline-receipt 0 0 'empty 0.0 0.0 0.0 1.0 0 (vector))
      (let* ((n-workers   (%resolve-staged-workers k max-workers))
             (prep-boxes  (let ((v (make-vector k #f)))
                            (let lp ((i 0))
                              (when (fx< i k)
                                (vector-set! v i (make-atomic-box #f))
                                (lp (fx+ i 1))))
                            v))
             (done-vec    (make-vector k #f))
             (res-vec     (make-vector k #f))
             (prep-ms-vec (make-vector k 0.0))
             (exec-ms-vec (make-vector k 0.0))
             (dev-act-b   (make-atomic-fxbox 0))
             (dev-peak-b  (make-atomic-fxbox 0))
             ;; Submit Stage 1 onto the persistent Chase-Lev `WSDeque` Actor Pool
             ;; with chunk-size 1 so workers dynamically steal uneven compile loads.
             (ws-handle
              (default-ws-pool-submit-async!
                n-workers k
                (lambda (_tid _scratch lo hi)
                  (let lp ((idx lo))
                    (when (fx< idx hi)
                      (let* ((it  (vector-ref item-vec idx))
                             (pt0 (now-s))
                             (pub (with-catch
                                    (lambda (ex) (cons 'error ex))
                                    (lambda () (cons 'ok (prepare-fn it idx)))))
                             (pdt (fl* (fl- (now-s) pt0) 1000.0)))
                        (atomic-box-set! (vector-ref prep-boxes idx)
                                         (cons pub pdt)
                                         (memory-order release)))
                      (lp (fx+ idx 1)))))
                1)))
        (unwind-protect
          ;; Stage 2 Exclusive Single-Lane Device Consumer: out-of-order ready-scan
          ;; eliminates head-of-line compile stalls while guaranteeing
          ;; `max_concurrent_device == 1`.
          (let consume ((done-n 0))
            (when (fx< done-n k)
              (let scan ((i 0) (prog? #f) (dn done-n))
                (if (fx>= i k)
                  (begin
                    (unless prog? (host-thread-yield!))
                    (consume dn))
                  (if (vector-ref done-vec i)
                    (scan (fx+ i 1) prog? dn)
                    (let ((slot (atomic-box-ref (vector-ref prep-boxes i) (memory-order acquire))))
                      (if (not (pair? slot))
                        (scan (fx+ i 1) prog? dn)
                        (let* ((pub (car slot))
                               (pdt (cdr slot))
                               (st  (car pub))
                               (pl  (cdr pub))
                               (it  (vector-ref item-vec i))
                               (act (fx+ (:- (atomic-fxbox-fetch-add! dev-act-b 1 (memory-order acquire-release)) :fixnum) 1)))
                          (%record-peak-atomic! dev-peak-b act)
                          (vector-set! done-vec i #t)
                          (vector-set! prep-ms-vec i pdt)
                          (let* ((et0 (now-s))
                                 (res (unwind-protect
                                        (execute-fn it i st pl)
                                        (atomic-fxbox-fetch-add! dev-act-b -1 (memory-order acquire-release))))
                                 (edt (fl* (fl- (now-s) et0) 1000.0)))
                            (vector-set! res-vec i res)
                            (vector-set! exec-ms-vec i edt))
                          (scan (fx+ i 1) #t (fx+ dn 1))))))))))
          (ws-pool-await-async! ws-handle))
        (let lp ((i 0) (sp 0.0) (se 0.0))
          (if (fx>= i k)
            (let* ((wall-ms (flmax 0.001 (fl* (fl- (now-s) t0) 1000.0)))
                   (sum-ms  (fl+ sp se))
                   (speedup (fl/ (flmax wall-ms sum-ms) wall-ms))
                   (peak    (:- (atomic-fxbox-ref dev-peak-b (memory-order acquire)) :fixnum)))
              (make-staged-pipeline-receipt
                k n-workers 'two-stage-exclusive-device
                wall-ms sp se speedup peak res-vec))
            (lp (fx+ i 1)
                (fl+ sp (vector-ref prep-ms-vec i))
                (fl+ se (vector-ref exec-ms-vec i)))))))))

;; Pure CPU / CST parallel fan-out directly on the persistent Chase-Lev `WSDeque`
;; Actor Pool (for workloads without exclusive device contention), returning
;; results in canonical `0..k-1` order.
(def (run-parallel-ws-items! items
                             (eval-fn : :procedure)
                             max-workers: (max-workers : :fixnum := 0))
  => staged-pipeline-receipt
  (let* ((item-vec (%items->vector items))
         (k        (vector-length item-vec))
         (t0       (now-s)))
    (if (fx= k 0)
      (make-staged-pipeline-receipt 0 0 'empty 0.0 0.0 0.0 1.0 0 (vector))
      (let* ((n-workers (%resolve-staged-workers k max-workers))
             (res-boxes (let ((v (make-vector k #f)))
                          (let lp ((i 0))
                            (when (fx< i k)
                              (vector-set! v i (make-atomic-box #f))
                              (lp (fx+ i 1))))
                          v)))
        (default-ws-pool-for-each-range!
          n-workers k
          (lambda (_tid _scratch lo hi)
            (let lp ((idx lo))
              (when (fx< idx hi)
                (let* ((wt0 (now-s))
                       (res (eval-fn (vector-ref item-vec idx) idx))
                       (wdt (fl* (fl- (now-s) wt0) 1000.0)))
                  (atomic-box-set! (vector-ref res-boxes idx)
                                   (cons res wdt)
                                   (memory-order release)))
                (lp (fx+ idx 1)))))
          1)
        (let ((res-vec (make-vector k #f)))
          (let lp ((i 0) (sum-ms 0.0))
            (if (fx>= i k)
              (let* ((wall-ms (flmax 0.001 (fl* (fl- (now-s) t0) 1000.0)))
                     (speedup (fl/ (flmax wall-ms sum-ms) wall-ms)))
                (make-staged-pipeline-receipt
                  k n-workers 'parallel-ws-pool
                  wall-ms 0.0 sum-ms speedup n-workers res-vec))
              (let ((pub (atomic-box-ref (vector-ref res-boxes i) (memory-order acquire))))
                (when (pair? pub)
                  (vector-set! res-vec i (car pub)))
                (lp (fx+ i 1) (fl+ sum-ms (if (pair? pub) (cdr pub) 0.0)))))))))))

(defstruct cooperative-wave-mux-receipt
  ((count                  : :fixnum)
   (yields-total           : :fixnum)
   (resumes-total          : :fixnum)
   (hot-before-cold        : :fixnum)
   (max-parked             : :fixnum)
   (wall-ms                : :flonum)
   (results                : :vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#cooperative-wave-mux-receipt)

(def +default-coop-wave-yield-reasons+
  '(cold-expert-staging gpu-ticket-pending bpat-kstar-backpressure layer-slice))

(def (%coop-payload-ready? payload ready-fn) => :boolean
  (cond
    ((ws-async-handle? payload)
     (ws-pool-async-ready? (:- payload ws-async-handle)))
    ((and (pair? payload) (procedure? (cdr payload)))
     (not (fx= (:- ((:- (cdr payload) :procedure) (car payload)) :fixnum) 0)))
    ((procedure? ready-fn)
     (if ((:- ready-fn :procedure) payload) #t #f))
    (else #t)))

;; Cooperative SRFI-226 Delimited-Continuation Wave Multiplexer (Native Scheme Pillar 3):
;; Runs `thunks` (`0..k-1`) inside `actor-continuation-lane` (`kont-actor-scheduler`)
;; with opt-in `yield-reasons` bound on `current-wave-coop-yield-reasons`.
;; Whenever wave `i` suspends on cold staging (`ws-async-handle`) or pending GPU ticket
;; (`(cons ticket poll-fn)`), it parks in O(1) with zero tensor copy and ready hot
;; waves `j` run immediately on the exclusive device lane; parked continuations resume
;; exact-once via `actor-exec-resume-actor!` as soon as their wait-free readiness probe
;; turns `#t`, returning canonical `0..k-1` ordered results.
(def (run-cooperative-actor-wave-mux! thunks
                                      scheduler:     (sched-opt #f)
                                      yield-reasons: (yield-reasons : :list := +default-coop-wave-yield-reasons+)
                                      ready-fn:      (ready-fn #f)
                                      priority-fn:   (priority-fn #f))
  => cooperative-wave-mux-receipt
  (let* ((tvec (let ((v (%items->vector thunks))) v))
         (k    (vector-length tvec))
         (t0   (now-s)))
    (if (fx= k 0)
      (make-cooperative-wave-mux-receipt 0 0 0 0 0 0.0 (vector))
      (let* ((owned?    (not (kont-actor-scheduler? sched-opt)))
             (sched     (if owned?
                          (create-kont-actor-scheduler 'kont-coop-wave-mux (fxmax 64 (fx* k 2)))
                          (:- sched-opt kont-actor-scheduler)))
             (results   (make-vector k #f))
             (done-v    (make-vector k #f))
             (parked    '())
             (yields    0)
             (resumes   0)
             (hot-first 0)
             (max-pk    0)
             (any-pk?   #f))
        (unwind-protect
          (parameterize ((current-wave-coop-yield-reasons yield-reasons))
            ;; Pass 1: Launch all waves; cold-miss / pending-ticket waves yield immediately
            ;; so hot waves complete with zero head-of-line blocking!
            (let lp ((i 0))
              (when (fx< i k)
                (let* ((th   (:- (vector-ref tvec i) :procedure))
                       (prio (if (procedure? priority-fn)
                               (:- ((:- priority-fn :procedure) i) :fixnum)
                               0)))
                  (let-values (((st val) (actor-exec-run-actor! sched prio th)))
                    (cond
                      ((eq? st 'done)
                       (vector-set! results i val)
                       (vector-set! done-v i #t)
                       (when any-pk?
                         (set! hot-first (fx+ hot-first 1))))
                      ((and (eq? st 'suspended) (suspended-actor? val))
                       (set! yields (fx+ yields 1))
                       (set! any-pk? #t)
                       (set! parked (cons (cons i (:- val suspended-actor)) parked))
                       (let ((plen (length parked)))
                         (when (fx> plen max-pk) (set! max-pk plen))))
                      (else
                       (error "run-cooperative-actor-wave-mux!: wave failed to run" i st)))))
                (lp (fx+ i 1))))
            ;; Pass 2: Drain parked continuations in FIFO readiness order (zero sleep, wait-free poll).
            (set! parked (reverse parked))
            (let drain ()
              (when (pair? parked)
                (let ((progressed? #f)
                      (still       '()))
                  (let scan ((ps parked))
                    (when (pair? ps)
                      (let* ((entry (car ps))
                             (idx   (:- (car entry) :fixnum))
                             (fb    (:- (cdr entry) suspended-actor))
                             (pay   (suspended-actor-payload fb)))
                        (if (%coop-payload-ready? pay ready-fn)
                          (begin
                            (set! progressed? #t)
                            (set! resumes (fx+ resumes 1))
                            (let-values (((st val) (actor-exec-resume-actor! sched fb 'ready)))
                              (cond
                                ((eq? st 'done)
                                 (vector-set! results idx val)
                                 (vector-set! done-v idx #t))
                                ((and (eq? st 'suspended) (suspended-actor? val))
                                 (set! yields (fx+ yields 1))
                                 (set! still (cons (cons idx (:- val suspended-actor)) still)))
                                (else
                                 (error "run-cooperative-actor-wave-mux!: wave resume failed" idx st)))))
                          (set! still (cons entry still))))
                      (scan (cdr ps))))
                  (set! parked (reverse still))
                  (when (pair? parked)
                    (unless progressed?
                      ;; Event-driven zero-CPU wait when idle on a `ws-async-handle`
                      ;; so the drain loop NEVER steals SMP VM processors from worker actors!
                      (let ((head-pay (suspended-actor-payload (:- (cdar parked) suspended-actor))))
                        (if (ws-async-handle? head-pay)
                          (ws-pool-async-wait-ready! (:- head-pay ws-async-handle))
                          (host-thread-yield!))))
                    (drain)))))
            (let ((wall-ms (flmax 0.001 (fl* (fl- (now-s) t0) 1000.0))))
              (make-cooperative-wave-mux-receipt
                k yields resumes hot-first max-pk wall-ms results)))
          (when owned?
            (actor-exec-continuation-scheduler-close! sched)))))))

(.def (StagedDevicePipeline. self [])
  max-workers: 0
  yield-reasons: +default-coop-wave-yield-reasons+
  .run-staged:
  (lambda (items prepare-fn execute-fn)
    (run-staged-device-pipeline! items prepare-fn execute-fn
                                 max-workers: (.@ self max-workers)))
  .run-parallel:
  (lambda (items eval-fn)
    (run-parallel-ws-items! items eval-fn
                            max-workers: (.@ self max-workers)))
  .run-coop-wave-mux:
  (lambda (thunks)
    (run-cooperative-actor-wave-mux! thunks
                                     yield-reasons: (.@ self yield-reasons))))

(force-object StagedDevicePipeline.)

(def (staged-device-pipeline-sealed?) => :boolean
  (if (object? StagedDevicePipeline.) #t #f))
