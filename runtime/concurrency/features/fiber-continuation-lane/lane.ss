;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/fiber-continuation-lane/lane
;;; Feature:   `(concurrency +fiber-continuation-lane)` SRFI-226 delimited-continuation
;;;            cooperative actor and algebraic effect lane
;;;
;;;   Owns lock-free 60-bit continuation state headers (`PENDING`, `RESUMED`,
;;;   `ABORTED`, `CLONING`), QSBR-safe memory-pressure draining (snapshotting
;;;   candidates without premature removal and deterministically aborting dirty
;;;   actors so affine resources never leak), race-free COW multi-shot cloning
;;;   (disarming rollback atomically on publish), exact-once atomic scheduler
;;;   shutdown draining all parked affine resources, wait-free `O(1)` suspended
;;;   count telemetry, and zero-closure `unwind-protect` locking.
;;;
;;; Strictly ZERO server imports, ZERO C/FFI imports, ZERO `Any`, ZERO `(thread-sleep!)`.

(import :std/sync/atomic
        "./types.ss"
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  with-sched-lock
  fiber-lane-register-effect-handlers!
  fiber-lane-effect-handler-installed?
  fiber-lane-effect-handler-metrics
  +FIBER-PENDING+
  +FIBER-RESUMED+
  +FIBER-ABORTED+
  +FIBER-CLONING+
  (struct-out suspended-fiber)
  (struct-out kont-fiber-scheduler)
  suspended-fiber-state
  suspended-fiber-mode
  suspended-fiber-dirty?
  suspended-fiber-epoch
  suspended-fiber-live-cont
  create-kont-fiber-scheduler
  actor-exec-continuation-scheduler-closed?
  actor-exec-continuation-scheduler-close!
  actor-exec-continuation-scheduler-max-parked
  actor-exec-run-fiber!
  actor-exec-fiber-yield!
  actor-exec-resume-fiber!
  actor-exec-abort-fiber!
  actor-exec-clone-fiber!
  actor-exec-invalidate-fiber!
  actor-exec-fiber-min-parked-epoch
  actor-exec-drain-mem-preempted!
  actor-exec-fiber-scheduler-suspended-count
  actor-exec-with-effect-handlers
  actor-exec-with-tail-effect-handlers
  actor-exec-perform-effect!
  actor-exec-resume-effect!
  actor-exec-record-lane-c-resume!
  actor-exec-tail-handler
  actor-exec-lane-c-dirty-drain-aborts
  actor-exec-lane-c-closed-rejects
  actor-exec-lane-c-rollback-drop-faults
  actor-exec-continuation-metrics-alist
  actor-exec-continuation-telemetry-entries
  actor-exec-reset-continuation-counters!
  (interface-out FiberContinuationLaneIface)
  make-fiber-continuation-lane-iface)

(defrules with-sched-lock ()
  ((_ mu body ...)
   (with-completion-fifo-gate mu body ...)))

;; Unified 60-bit inline atomic actor continuation header:
;;   `state:2 | mode:1 | dirty:1 | gen:12 | epoch:44`.
(def +FIBER-PENDING+ +CONT-STATE-PENDING+)
(def +FIBER-RESUMED+ +CONT-STATE-RESUMED+)
(def +FIBER-ABORTED+ +CONT-STATE-ABORTED+)
(def +FIBER-CLONING+ +CONT-STATE-CLONING+)

;; Compiled 128B cache-line-isolated `still-telemetry-sink` for Lane C counters.
(def %lane-c-tags
  '(lane-c-yields lane-c-resumes lane-c-mem-preemptions lane-c-aborts
    lane-c-clones lane-c-invalidations lane-c-resource-drops
    lane-c-barrier-rejections lane-c-dirty-drain-aborts lane-c-closed-rejections
    lane-c-rollback-drop-faults))
(def (%make-lane-c-sink) (make-still-telemetry-sink 16 %lane-c-tags))
(def %lane-c-sink-box (make-atomic-box (%make-lane-c-sink)))
(def (%lane-c-sink) (atomic-box-ref %lane-c-sink-box (memory-order acquire)))
(def %lane-c-slot-yields              0)
(def %lane-c-slot-resumes             1)
(def %lane-c-slot-preempts            2)
(def %lane-c-slot-aborts              3)
(def %lane-c-slot-clones              4)
(def %lane-c-slot-invalidations       5)
(def %lane-c-slot-res-drops           6)
(def %lane-c-slot-barriers            7)
(def %lane-c-slot-dirty-drain-abort   8)
(def %lane-c-slot-closed-rejects      9)
(def %lane-c-slot-rollback-drop-fault 10)

(def (%lane-c-sum (slot : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _last)
                (telemetry-sink-read-slot (%lane-c-sink) slot)))
    (fxmax 0 sum)))

(def (%lane-c-add! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0)
    (telemetry-sink-record-slot! (%lane-c-sink) slot delta))
  (void))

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
   (queues            :~ hash-table?)
   closed-b
   suspended-count-b
   (max-parked        : :fixnum))
  final: #t
  id: tao3k/kontinuum#kont-fiber-scheduler)

(def (create-kont-fiber-scheduler (name : :symbol := 'kont-wave-prompt)
                                  (max-parked : :fixnum := 1024))
  => kont-fiber-scheduler
  (make-kont-fiber-scheduler
    (make-prompt-token name)
    (make-completion-fifo-gate 'kont-actor-sched)
    (make-atomic-fxbox 1)
    (make-hash-table-eq)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (fxmax 1 max-parked)))

(def (actor-exec-continuation-scheduler-closed? (sched : kont-fiber-scheduler)) => :boolean
  (using (sc sched :- kont-fiber-scheduler)
    (fx= (:- (atomic-fxbox-ref sc.closed-b (memory-order acquire)) :fixnum) 1)))

(def (actor-exec-continuation-scheduler-max-parked (sched : kont-fiber-scheduler)) => :fixnum
  (using (sc sched :- kont-fiber-scheduler)
    sc.max-parked))

;; Wait-free O(1) parked actor count.
(def (actor-exec-fiber-scheduler-suspended-count (sched : kont-fiber-scheduler)) => :fixnum
  (using (sc sched :- kont-fiber-scheduler)
    (fxmax 0 (:- (atomic-fxbox-ref sc.suspended-count-b (memory-order acquire)) :fixnum))))

;; Atomically validates openness and capacity under `sc.mu` before O(1) cons
;; insertion so post-close or over-capacity parks never enter `sc.queues`.
(def (%try-enqueue-suspended-actor! (sched : kont-fiber-scheduler) (f : suspended-fiber))
  => :symbol
  (using ((sc sched :- kont-fiber-scheduler)
          (fb f :- suspended-fiber))
    (:-
      (with-sched-lock sc.mu
        (cond
         ((fx= (:- (atomic-fxbox-ref sc.closed-b (memory-order acquire)) :fixnum) 1)
          (%lane-c-add! %lane-c-slot-closed-rejects 1)
          'scheduler-closed)
         ((fx>= (:- (atomic-fxbox-ref sc.suspended-count-b (memory-order acquire)) :fixnum) sc.max-parked)
          'capacity-exceeded)
         (else
          (let ((cur (or (hash-get sc.queues fb.reason) '())))
            (hash-put! sc.queues fb.reason (cons f cur))
            (atomic-fxbox-fetch-add! sc.suspended-count-b 1 (memory-order release))
            'ok))))
      :symbol)))

;; Removes `f` from `sc.queues[f.reason]` under `sc.mu` and decrements
;; `suspended-count-b` strictly once when `f` was actually present.
(def (%remove-suspended-actor! (sched : kont-fiber-scheduler) (f : suspended-fiber))
  => :void
  (using ((sc sched :- kont-fiber-scheduler)
          (fb f :- suspended-fiber))
    (with-sched-lock sc.mu
      (let ((cur (hash-get sc.queues fb.reason)))
        (when (pair? cur)
          (let lp ((xs cur) (acc '()) (found? #f))
            (cond
             ((null? xs)
              (when found?
                (hash-put! sc.queues fb.reason (reverse acc))
                (atomic-fxbox-fetch-sub! sc.suspended-count-b 1 (memory-order release))))
             ((eq? (car xs) f)
              (lp (cdr xs) acc #t))
             (else
              (lp (cdr xs) (cons (car xs) acc) found?))))))))
  (void))

;; Immediately settles a never-published actor continuation and drops its affine
;; resources in LIFO order when enqueue is rejected (`scheduler-closed` or full).
(def (%abort-unregistered-actor! (fb : suspended-fiber)) => :void
  (let ((cur (suspended-fiber-header-word fb)))
    (struct-atomic-fx-set! suspended-fiber fb header
                           (cont-word-with-state cur +FIBER-ABORTED+)
                           release))
  (struct-atomic-set! suspended-fiber fb cont #f release)
  (struct-atomic-set! suspended-fiber fb promote #f release)
  (%lane-c-add! %lane-c-slot-aborts 1)
  (let ((rs (suspended-fiber-resources fb)))
    (when (pair? rs)
      (let ((nd (drop-continuation-resources! rs)))
        (%lane-c-add! %lane-c-slot-res-drops nd))))
  (void))

(def (%eval-inside-wave-prompt (sched : kont-fiber-scheduler)
                               (priority : :fixnum)
                               (thunk : :procedure))
  (if (actor-exec-continuation-scheduler-closed? sched)
    (begin
      (%lane-c-add! %lane-c-slot-closed-rejects 1)
      (values 'scheduler-closed #f))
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
                        (fid        (:- (atomic-fxbox-fetch-add! sc.next-id 1 (memory-order acquire-release)) :fixnum))
                        (hdr        (cont-word-pack +FIBER-PENDING+ +CONT-MODE-ONE-SHOT+ #f 0 cap-ep))
                        (fb         (make-suspended-fiber
                                      fid priority reason payload hdr k promote-fn resources demand)))
                   (%lane-c-add! %lane-c-slot-yields 1)
                   (when (eq? reason 'mem-pressure)
                     (%lane-c-add! %lane-c-slot-preempts 1))
                   (let ((enq-st (%try-enqueue-suspended-actor! sched fb)))
                     (if (eq? enq-st 'ok)
                       (cons 'suspended fb)
                       (begin
                         (%abort-unregistered-actor! fb)
                         (cons enq-st #f)))))))))
        (values (car outcome) (cdr outcome))))))

;; Run `thunk` as a SRFI-226 delimited actor inside `sched`'s wave prompt.
(def (actor-exec-run-fiber! (sched : kont-fiber-scheduler)
                          (priority : :fixnum)
                          (thunk : :procedure))
  (%eval-inside-wave-prompt sched priority thunk))

;; Yield the active actor to `sched` via native one-shot shift with commit-barrier
;; protection and affine resource + demand + 44-bit QSBR epoch capture.
(def (actor-exec-fiber-yield! (sched : kont-fiber-scheduler) (reason : :symbol) payload)
  (using (sc sched :- kont-fiber-scheduler)
    (let ((crossed (find-crossed-commit-barrier sc.prompt-token)))
      (when crossed
        (%lane-c-add! %lane-c-slot-barriers 1)
        (raise (make-commit-barrier-error (:- crossed :symbol) 'fiber-yield reason))))
    (let* ((cap-ep    (:- ((%fiber-effect-hooks-current-epoch (%effect-hooks))) :fixnum))
           (resources (capture-continuation-resources sc.prompt-token))
           (demand    (capture-frame-demand-descriptor sc.prompt-token resources)))
      (shift-one-shot-to-control-prompt
        sc.prompt-token
        (lambda (k promote-fn)
          (vector reason payload k promote-fn resources demand cap-ep))))))

;; Wait-free dependency-inversion hook box populated at load time by
;; `runtime/continuation/features/effect-handlers/handlers.ss` so
;; `runtime/concurrency` stays strictly below `runtime/continuation` (zero cycle).
(defstruct %fiber-effect-hooks
  (with-handlers with-tail-handlers perform resume tail-handler installed? reset-metrics current-epoch metrics)
  final: #t)

(def %fiber-effect-hooks-box
  (make-atomic-box
    (make-%fiber-effect-hooks
      (lambda (_ht _thunk _pn) (error "effect-handlers module not loaded"))
      (lambda (_ht _thunk _pn) (error "effect-handlers module not loaded"))
      (lambda (tag _payload)   (error "effect-handlers module not loaded" tag))
      (lambda (_ek _val)       (error "effect-handlers module not loaded"))
      (lambda (_fn)            (error "effect-handlers module not loaded"))
      (lambda (_tag) #f)
      (lambda () (void))
      (lambda () 0)
      (lambda () '()))))

(def (fiber-lane-register-effect-handlers! (with-h : :procedure)
                                           (with-tail-h : :procedure)
                                           (perf : :procedure)
                                           (res : :procedure)
                                           (mk-tail : :procedure)
                                           (inst? : :procedure)
                                           (rst : :procedure)
                                           (cur-ep : :procedure)
                                           (metrics-fn : :procedure))
  => :void
  (atomic-box-set! %fiber-effect-hooks-box
    (make-%fiber-effect-hooks with-h with-tail-h perf res mk-tail inst? rst cur-ep metrics-fn)
    (memory-order release))
  (void))

(def (%effect-hooks) => %fiber-effect-hooks
  (:- (atomic-box-ref %fiber-effect-hooks-box (memory-order acquire))
      %fiber-effect-hooks))

(def (fiber-lane-effect-handler-installed? (tag : :symbol)) => :boolean
  (let ((h (%effect-hooks)))
    (not (not ((%fiber-effect-hooks-installed? h) tag)))))

(def (fiber-lane-effect-handler-metrics)
  ((%fiber-effect-hooks-metrics (%effect-hooks))))

(def (actor-exec-with-effect-handlers (handler-table :~ hash-table?)
                                    (thunk : :procedure)
                                    (prompt-name : :symbol := 'kont-lane-c-effect))
  ((%fiber-effect-hooks-with-handlers (%effect-hooks)) handler-table thunk prompt-name))

(def (actor-exec-with-tail-effect-handlers (handler-table :~ hash-table?)
                                         (thunk : :procedure)
                                         (prompt-name : :symbol := 'kont-lane-c-effect))
  ((%fiber-effect-hooks-with-tail-handlers (%effect-hooks)) handler-table thunk prompt-name))

(def (actor-exec-record-lane-c-resume!) => :void
  (%lane-c-add! %lane-c-slot-resumes 1)
  (void))

(def (actor-exec-perform-effect! (tag : :symbol) payload)
  (%lane-c-add! %lane-c-slot-yields 1)
  (when (eq? tag 'mem-pressure)
    (%lane-c-add! %lane-c-slot-preempts 1))
  ((%fiber-effect-hooks-perform (%effect-hooks)) tag payload))

(def (actor-exec-resume-effect! ek val)
  (%lane-c-add! %lane-c-slot-resumes 1)
  ((%fiber-effect-hooks-resume (%effect-hooks)) ek val))

(def (actor-exec-tail-handler (fn : :procedure))
  ((%fiber-effect-hooks-tail-handler (%effect-hooks))
    (lambda (payload)
      (let ((res (fn payload)))
        (%lane-c-add! %lane-c-slot-resumes 1)
        res))))

(def (%claim-actor-header! (fb : suspended-fiber) (target : :fixnum) (require-clean? : :boolean))
  (let lp ()
    (let* ((cur (suspended-fiber-header-word fb))
           (st  (cont-word-state cur)))
      (cond
       ((fx= st +FIBER-CLONING+)
        (host-thread-yield!)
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

;; Atomically invalidate a parked actor (`dirty = 1, gen + 1`) via 60-bit CAS.
(def (actor-exec-invalidate-fiber! (fiber : suspended-fiber)) => :boolean
  (let lp ()
    => :boolean
    (let* ((cur (suspended-fiber-header-word fiber))
           (st  (cont-word-state cur)))
      (cond
       ((fx= st +FIBER-CLONING+)
        (host-thread-yield!)
        (lp))
       ((not (fx= st +FIBER-PENDING+)) #f)
       ((cont-word-dirty? cur) #t)
       (else
        (let* ((des  (cont-word-mark-dirty cur))
               (prev (:- (struct-atomic-cas! suspended-fiber fiber header cur des acquire-release)
                         :fixnum)))
          (if (fx= prev cur)
            (begin
              (%lane-c-add! %lane-c-slot-invalidations 1)
              #t)
            (lp))))))))

;; Atomically claim a clean parked actor (`PENDING & dirty=0 -> RESUMED`), scrub
;; inline GC roots, remove from scheduler queue, and resume with `val`.
;; Rejects resume fail-closed once `sched` has been closed.
(def (actor-exec-resume-fiber! (sched : kont-fiber-scheduler)
                             (fiber : suspended-fiber)
                             val)
  (if (actor-exec-continuation-scheduler-closed? sched)
    (begin
      (%lane-c-add! %lane-c-slot-closed-rejects 1)
      (values 'scheduler-closed #f))
    (let-values (((status _w) (%claim-actor-header! fiber +FIBER-RESUMED+ #t)))
      (cond
       ((eq? status 'ok)
        (let ((proc (:- (struct-atomic-swap! suspended-fiber fiber cont #f acquire-release)
                        :procedure)))
          (struct-atomic-set! suspended-fiber fiber promote #f release)
          (%remove-suspended-actor! sched fiber)
          (%lane-c-add! %lane-c-slot-resumes 1)
          (let ((outcome (proc val)))
            (values (car outcome) (cdr outcome)))))
       ((eq? status 'invalidated)
        (values 'invalidated #f))
       (else
        (values 'already-settled #f))))))

;; Atomically abort a pending actor (`PENDING -> ABORTED`, clean or dirty), scrub
;; inline GC roots, remove from queue, and drop affine resources in LIFO order.
(def (actor-exec-abort-fiber! (sched : kont-fiber-scheduler) (fiber : suspended-fiber))
  => :boolean
  (let-values (((status _w) (%claim-actor-header! fiber +FIBER-ABORTED+ #f)))
    (if (eq? status 'ok)
      (begin
        (struct-atomic-set! suspended-fiber fiber cont #f release)
        (struct-atomic-set! suspended-fiber fiber promote #f release)
        (%remove-suspended-actor! sched fiber)
        (%lane-c-add! %lane-c-slot-aborts 1)
        (let ((rs (suspended-fiber-resources fiber)))
          (when (pair? rs)
            (let ((nd (drop-continuation-resources! rs)))
              (%lane-c-add! %lane-c-slot-res-drops nd))))
        #t)
      #f)))

;; Race-free COW multi-shot clone: verifies scheduler openness under `sc.mu`
;; before publishing `dup` and immediately disarms `rollback-rs?` on publish,
;; preventing both double-drops and post-close clone resource leaks.
(def (actor-exec-clone-fiber! (sched : kont-fiber-scheduler) (fiber : suspended-fiber))
  (if (actor-exec-continuation-scheduler-closed? sched)
    (begin
      (%lane-c-add! %lane-c-slot-closed-rejects 1)
      'scheduler-closed)
    (let-values (((status locked-w) (%claim-actor-header! fiber +FIBER-CLONING+ #t)))
      (cond
       ((eq? status 'invalidated) 'invalidated)
       ((not (eq? status 'ok)) 'already-settled)
       (else
        (let* ((lw (:- locked-w :fixnum))
               (orig-mode (cont-word-mode lw))
               (orig-ep   (cont-word-epoch lw))
               (rs        (suspended-fiber-resources fiber))
               (dem       (suspended-fiber-demand fiber))
               (rollback-rs? #f)
               (prev-eh    (current-exception-handler)))
          (with-exception-handler
            (lambda (e)
              (with-exception-handler prev-eh
                (lambda ()
                  (when rollback-rs?
                    (set! rollback-rs? #f)
                    (with-catch
                      (lambda (_drop-err)
                        (%lane-c-add! %lane-c-slot-rollback-drop-fault 1)
                        (void))
                      (lambda () (drop-continuation-resources! rs))))
                  (struct-atomic-fx-set! suspended-fiber fiber header
                                         (cont-word-promote-pending lw orig-mode)
                                         release)))
              (prev-eh e))
            (lambda ()
              (when (pair? rs)
                (clone-continuation-resources! rs)
                (set! rollback-rs? #t))
              (let ((promote-fn (struct-atomic-ref suspended-fiber fiber promote acquire))
                    (proc       (:- (struct-atomic-ref suspended-fiber fiber cont acquire)
                                    :procedure)))
                (when (procedure? promote-fn)
                  (promote-fn)
                  (struct-atomic-set! suspended-fiber fiber promote #f release))
                (using ((sc sched :- kont-fiber-scheduler)
                        (fb fiber :- suspended-fiber))
                  (let* ((fid (:- (atomic-fxbox-fetch-add! sc.next-id 1 (memory-order acquire-release)) :fixnum))
                         (hdr (cont-word-pack +FIBER-PENDING+ +CONT-MODE-MULTI-SHOT+ #f 0 orig-ep))
                         (dup (make-suspended-fiber
                                fid fb.priority fb.reason fb.payload hdr proc #f rs dem))
                         (enq-st (%try-enqueue-suspended-actor! sched dup)))
                    (if (eq? enq-st 'ok)
                      (begin
                        ;; Disarm rollback strictly upon publish so concurrent abort
                        ;; of `dup` and parent cleanup can NEVER double-drop `rs`.
                        (set! rollback-rs? #f)
                        (%lane-c-add! %lane-c-slot-clones 1)
                        (struct-atomic-fx-set! suspended-fiber fiber header
                                               (cont-word-promote-pending lw +CONT-MODE-MULTI-SHOT+)
                                               release)
                        dup)
                      (begin
                        (when rollback-rs?
                          (set! rollback-rs? #f)
                          (when (pair? rs)
                            (let ((nd (drop-continuation-resources! rs)))
                              (%lane-c-add! %lane-c-slot-res-drops nd))))
                        (struct-atomic-fx-set! suspended-fiber fiber header
                                               (cont-word-promote-pending lw orig-mode)
                                               release)
                        enq-st)))))))))))))

;; Exact minimum pinned 44-bit QSBR epoch across all live parked actors in `sched`.
(def (actor-exec-fiber-min-parked-epoch (sched : kont-fiber-scheduler))
  (using (sc sched :- kont-fiber-scheduler)
    (with-sched-lock sc.mu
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
        mn))))

(def (%insert-actor-by-priority (f : suspended-fiber) (xs : :list)) => :list
  (cond
    ((null? xs) (list f))
    ((using ((fa f :- suspended-fiber)
             (fb (car xs) :- suspended-fiber))
       (or (fx> fa.priority fb.priority)
           (and (fx= fa.priority fb.priority) (fx< fa.id fb.id))))
     (cons f xs))
    (else (cons (car xs) (%insert-actor-by-priority f (cdr xs))))))

(def (%sort-actors-by-priority (xs : :list)) => :list
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      acc
      (lp (cdr rest) (%insert-actor-by-priority (car rest) acc)))))

;; QSBR-safe memory-pressure drain: snapshots up to `max-resume` priority-ordered
;; candidates WITHOUT popping them from `sc.queues` before settlement. Dirty
;; invalidated actors are deterministically aborted (dropping affine resources)
;; and NEVER counted as resumed.
(def (actor-exec-drain-mem-preempted! (sched : kont-fiber-scheduler)
                                    (pressure-level : :fixnum)
                                    (max-resume : :fixnum := 16))
  (if (or (fx>= pressure-level 2)
          (fx<= max-resume 0)
          (actor-exec-continuation-scheduler-closed? sched))
    (values 0 '())
    (using (sc sched :- kont-fiber-scheduler)
      (let ((batch
             (with-sched-lock sc.mu
               (let* ((sorted (%sort-actors-by-priority (or (hash-get sc.queues 'mem-pressure) '())))
                      (n      (fxmin max-resume (length sorted))))
                 (let lp ((i 0) (rest sorted) (take '()))
                   (if (or (fx>= i n) (null? rest))
                     (reverse take)
                     (lp (fx+ i 1) (cdr rest) (cons (car rest) take))))))))
        (let rlp ((xs batch) (cnt 0) (outs '()))
          (if (or (null? xs) (actor-exec-continuation-scheduler-closed? sched))
            (values cnt (reverse outs))
            (let ((fb (car xs)))
              (let-values (((st res) (actor-exec-resume-fiber! sched fb 'pressure-cleared)))
                (cond
                 ((eq? st 'scheduler-closed)
                  (values cnt (reverse outs)))
                 ((eq? st 'invalidated)
                  (when (actor-exec-abort-fiber! sched fb)
                    (%lane-c-add! %lane-c-slot-dirty-drain-abort 1))
                  (rlp (cdr xs) cnt (cons (list fb 'invalidated #f) outs)))
                 ((eq? st 'already-settled)
                  (rlp (cdr xs) cnt (cons (list fb 'already-settled #f) outs)))
                 (else
                  (rlp (cdr xs) (fx+ cnt 1) (cons (list fb st res) outs))))))))))))

;; Exact-once atomic shutdown fence: closes `sched`, snapshots every remaining
;; parked actor under `sc.mu`, and deterministically aborts all of them outside
;; `sc.mu` so affine resources drop cleanly and QSBR epochs reach `#f`.
(def (actor-exec-continuation-scheduler-close! (sched : kont-fiber-scheduler)) => :fixnum
  (using (sc sched :- kont-fiber-scheduler)
    (let ((prev (:- (atomic-fxbox-swap! sc.closed-b 1 (memory-order acquire-release)) :fixnum)))
      (if (not (fx= prev 0))
        0
        (let ((parked
               (with-sched-lock sc.mu
                 (let ((acc '()))
                   (hash-for-each
                     (lambda (_k q)
                       (for-each (lambda (fb) (set! acc (cons fb acc))) (:- q :list)))
                     sc.queues)
                   acc))))
          (let lp ((xs parked) (aborted 0 :- :fixnum))
            => :fixnum
            (if (null? xs)
              aborted
              (let ((ok? (actor-exec-abort-fiber! sched (:- (car xs) suspended-fiber))))
                (lp (cdr xs) (if ok? (fx+ aborted 1) aborted))))))))))

(def (actor-exec-lane-c-dirty-drain-aborts) => :fixnum
  (%lane-c-sum %lane-c-slot-dirty-drain-abort))

(def (actor-exec-lane-c-closed-rejects) => :fixnum
  (%lane-c-sum %lane-c-slot-closed-rejects))

(def (actor-exec-lane-c-rollback-drop-faults) => :fixnum
  (%lane-c-sum %lane-c-slot-rollback-drop-fault))

(def (actor-exec-continuation-metrics-alist) => :list
  (list (cons "lane_c_yields" (%lane-c-sum %lane-c-slot-yields))
        (cons "lane_c_resumes" (%lane-c-sum %lane-c-slot-resumes))
        (cons "lane_c_mem_preemptions" (%lane-c-sum %lane-c-slot-preempts))
        (cons "lane_c_aborts" (%lane-c-sum %lane-c-slot-aborts))
        (cons "lane_c_clones" (%lane-c-sum %lane-c-slot-clones))
        (cons "lane_c_invalidations" (%lane-c-sum %lane-c-slot-invalidations))
        (cons "lane_c_resource_drops" (%lane-c-sum %lane-c-slot-res-drops))
        (cons "lane_c_barrier_rejections" (%lane-c-sum %lane-c-slot-barriers))
        (cons "lane_c_dirty_drain_aborts" (%lane-c-sum %lane-c-slot-dirty-drain-abort))
        (cons "lane_c_closed_rejections" (%lane-c-sum %lane-c-slot-closed-rejects))
        (cons "lane_c_rollback_drop_faults" (%lane-c-sum %lane-c-slot-rollback-drop-fault))))

(def (actor-exec-continuation-telemetry-entries) => :list
  (telemetry-sink-snapshot (%lane-c-sink)))

(def (actor-exec-reset-continuation-counters!) => :void
  (atomic-box-set! %lane-c-sink-box (%make-lane-c-sink) (memory-order release))
  ((%fiber-effect-hooks-reset-metrics (%effect-hooks)))
  (void))

(defstruct %fiber-continuation-lane-adapter () final: #t)

(defmethod {create-scheduler %fiber-continuation-lane-adapter}
  (lambda (_self name max-parked) (create-kont-fiber-scheduler name max-parked)))
(defmethod {run-fiber! %fiber-continuation-lane-adapter}
  (lambda (_self sched priority thunk) (actor-exec-run-fiber! sched priority thunk)))
(defmethod {resume-fiber! %fiber-continuation-lane-adapter}
  (lambda (_self sched fiber val) (actor-exec-resume-fiber! sched fiber val)))
(defmethod {abort-fiber! %fiber-continuation-lane-adapter}
  (lambda (_self sched fiber) (actor-exec-abort-fiber! sched fiber)))
(defmethod {clone-fiber! %fiber-continuation-lane-adapter}
  (lambda (_self sched fiber) (actor-exec-clone-fiber! sched fiber)))
(defmethod {suspended-count %fiber-continuation-lane-adapter}
  (lambda (_self sched) (actor-exec-fiber-scheduler-suspended-count sched)))
(defmethod {close-scheduler! %fiber-continuation-lane-adapter}
  (lambda (_self sched) (actor-exec-continuation-scheduler-close! sched)))
(defmethod {metrics %fiber-continuation-lane-adapter}
  (lambda (_self) (actor-exec-continuation-metrics-alist)))

(def (make-fiber-continuation-lane-iface)
  (FiberContinuationLaneIface (make-%fiber-continuation-lane-adapter)))
