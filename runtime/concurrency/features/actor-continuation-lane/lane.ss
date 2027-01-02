;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
;;; Feature:   `(concurrency +actor-continuation-lane)` SRFI-226 delimited-continuation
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
  actor-continuation-lane-register-effect-handlers!
  actor-continuation-lane-effect-handler-installed?
  actor-continuation-lane-effect-handler-metrics
  +ACTOR-CONT-PENDING+
  +ACTOR-CONT-RESUMED+
  +ACTOR-CONT-ABORTED+
  +ACTOR-CONT-CLONING+
  (struct-out suspended-actor)
  (struct-out kont-actor-scheduler)
  suspended-actor-state
  suspended-actor-mode
  suspended-actor-dirty?
  suspended-actor-epoch
  suspended-actor-live-cont
  create-kont-actor-scheduler
  current-wave-actor-scheduler
  current-wave-coop-yield-reasons
  actor-exec-coop-yield-enabled?
  actor-exec-continuation-scheduler-closed?
  actor-exec-continuation-scheduler-close!
  actor-exec-continuation-scheduler-max-parked
  actor-exec-run-actor!
  actor-exec-actor-yield!
  actor-exec-resume-actor!
  actor-exec-abort-actor!
  actor-exec-clone-actor!
  actor-exec-invalidate-actor!
  actor-exec-actor-min-parked-epoch
  actor-exec-drain-mem-preempted!
  actor-exec-scheduler-suspended-count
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
  (interface-out ActorContinuationLaneIface)
  make-actor-continuation-lane-iface)

(defrules with-sched-lock ()
  ((_ mu body ...)
   (with-completion-fifo-gate mu body ...)))

;; Unified 60-bit inline atomic actor continuation header:
;;   `state:2 | mode:1 | dirty:1 | gen:12 | epoch:44`.
(def +ACTOR-CONT-PENDING+ +CONT-STATE-PENDING+)
(def +ACTOR-CONT-RESUMED+ +CONT-STATE-RESUMED+)
(def +ACTOR-CONT-ABORTED+ +CONT-STATE-ABORTED+)
(def +ACTOR-CONT-CLONING+ +CONT-STATE-CLONING+)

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

(defstruct suspended-actor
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
  id: tao3k/kontinuum#suspended-actor)

(def (suspended-actor-header-word (f : suspended-actor)) => :fixnum
  (:- (struct-atomic-ref suspended-actor f header acquire) :fixnum))

(def (suspended-actor-state (f : suspended-actor)) => :fixnum
  (cont-word-state (suspended-actor-header-word f)))

(def (suspended-actor-mode (f : suspended-actor)) => :symbol
  (if (fx= (cont-word-mode (suspended-actor-header-word f)) +CONT-MODE-MULTI-SHOT+)
    'multi-shot
    'one-shot))

(def (suspended-actor-dirty? (f : suspended-actor)) => :boolean
  (cont-word-dirty? (suspended-actor-header-word f)))

(def (suspended-actor-epoch (f : suspended-actor)) => :fixnum
  (cont-word-epoch (suspended-actor-header-word f)))

(def (suspended-actor-live-cont (f : suspended-actor))
  (struct-atomic-ref suspended-actor f cont acquire))

(defstruct kont-actor-scheduler
  (prompt-token
   mu
   next-id
   (queues            :~ hash-table?)
   closed-b
   suspended-count-b
   (max-parked        : :fixnum))
  final: #t
  id: tao3k/kontinuum#kont-actor-scheduler)

(def current-wave-actor-scheduler (make-parameter #f))
(def current-wave-coop-yield-reasons (make-parameter '()))

;; Fail-closed opt-in check for cooperative wave yielding:
;; returns `#t` iff the current dynamic extent executes inside a live
;; `kont-actor-scheduler` prompt, `reason` is explicitly enabled by the
;; enclosing wave multiplexer, and `current-commit-barrier-depth == 0`.
(def (actor-exec-coop-yield-enabled? (reason : :symbol)) => :boolean
  (let ((sc (current-wave-actor-scheduler)))
    (and (kont-actor-scheduler? sc)
         (not (actor-exec-continuation-scheduler-closed? (:- sc kont-actor-scheduler)))
         (fx= (current-commit-barrier-depth) 0)
         (let ((rs (current-wave-coop-yield-reasons)))
           (and (pair? rs) (if (memq reason rs) #t #f))))))

(def (create-kont-actor-scheduler (name : :symbol := 'kont-wave-prompt)
                                  (max-parked : :fixnum := 1024))
  => kont-actor-scheduler
  (make-kont-actor-scheduler
    (make-prompt-token name)
    (make-completion-fifo-gate 'kont-actor-sched)
    (make-atomic-fxbox 1)
    (make-hash-table-eq)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (fxmax 1 max-parked)))

(def (actor-exec-continuation-scheduler-closed? (sched : kont-actor-scheduler)) => :boolean
  (using (sc sched :- kont-actor-scheduler)
    (fx= (:- (atomic-fxbox-ref sc.closed-b (memory-order acquire)) :fixnum) 1)))

(def (actor-exec-continuation-scheduler-max-parked (sched : kont-actor-scheduler)) => :fixnum
  (using (sc sched :- kont-actor-scheduler)
    sc.max-parked))

;; Wait-free O(1) parked actor count.
(def (actor-exec-scheduler-suspended-count (sched : kont-actor-scheduler)) => :fixnum
  (using (sc sched :- kont-actor-scheduler)
    (fxmax 0 (:- (atomic-fxbox-ref sc.suspended-count-b (memory-order acquire)) :fixnum))))

;; Atomically validates openness and capacity under `sc.mu` before O(1) cons
;; insertion so post-close or over-capacity parks never enter `sc.queues`.
(def (%try-enqueue-suspended-actor! (sched : kont-actor-scheduler) (f : suspended-actor))
  => :symbol
  (using ((sc sched :- kont-actor-scheduler)
          (fb f :- suspended-actor))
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
(def (%remove-suspended-actor! (sched : kont-actor-scheduler) (f : suspended-actor))
  => :void
  (using ((sc sched :- kont-actor-scheduler)
          (fb f :- suspended-actor))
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
(def (%abort-unregistered-actor! (fb : suspended-actor)) => :void
  (let ((cur (suspended-actor-header-word fb)))
    (struct-atomic-fx-set! suspended-actor fb header
                           (cont-word-with-state cur +ACTOR-CONT-ABORTED+)
                           release))
  (struct-atomic-set! suspended-actor fb cont #f release)
  (struct-atomic-set! suspended-actor fb promote #f release)
  (%lane-c-add! %lane-c-slot-aborts 1)
  (let ((rs (suspended-actor-resources fb)))
    (when (pair? rs)
      (let ((nd (drop-continuation-resources! rs)))
        (%lane-c-add! %lane-c-slot-res-drops nd))))
  (void))

(def (%eval-inside-wave-prompt (sched : kont-actor-scheduler)
                               (priority : :fixnum)
                               (thunk : :procedure))
  (if (actor-exec-continuation-scheduler-closed? sched)
    (begin
      (%lane-c-add! %lane-c-slot-closed-rejects 1)
      (values 'scheduler-closed #f))
    (using (sc sched :- kont-actor-scheduler)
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
                           (lambda ()
                             (parameterize ((current-wave-actor-scheduler sched))
                               (cons 'done (thunk))))))))))
               (lambda (yield-vec)
                 (let* ((reason     (:- (vector-ref yield-vec 0) :symbol))
                        (payload    (vector-ref yield-vec 1))
                        (k          (:- (vector-ref yield-vec 2) :procedure))
                        (promote-fn (vector-ref yield-vec 3))
                        (resources  (:- (vector-ref yield-vec 4) :list))
                        (demand     (:- (vector-ref yield-vec 5) frame-demand-descriptor))
                        (cap-ep     (:- (vector-ref yield-vec 6) :fixnum))
                        (fid        (:- (atomic-fxbox-fetch-add! sc.next-id 1 (memory-order acquire-release)) :fixnum))
                        (hdr        (cont-word-pack +ACTOR-CONT-PENDING+ +CONT-MODE-ONE-SHOT+ #f 0 cap-ep))
                        (fb         (make-suspended-actor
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
(def (actor-exec-run-actor! (sched : kont-actor-scheduler)
                          (priority : :fixnum)
                          (thunk : :procedure))
  (%eval-inside-wave-prompt sched priority thunk))

;; Yield the active actor to `sched` via native one-shot shift with commit-barrier
;; protection and affine resource + demand + 44-bit QSBR epoch capture.
(def (actor-exec-actor-yield! (sched : kont-actor-scheduler) (reason : :symbol) payload)
  (using (sc sched :- kont-actor-scheduler)
    (let ((crossed (find-crossed-commit-barrier sc.prompt-token)))
      (when crossed
        (%lane-c-add! %lane-c-slot-barriers 1)
        (raise (make-commit-barrier-error (:- crossed :symbol) 'actor-yield reason))))
    (let* ((cap-ep    (:- ((%actor-effect-hooks-current-epoch (%effect-hooks))) :fixnum))
           (resources (capture-continuation-resources sc.prompt-token))
           (demand    (capture-frame-demand-descriptor sc.prompt-token resources)))
      (shift-one-shot-to-control-prompt
        sc.prompt-token
        (lambda (k promote-fn)
          (vector reason payload k promote-fn resources demand cap-ep))))))

;; Wait-free dependency-inversion hook box populated at load time by
;; `runtime/continuation/features/effect-handlers/handlers.ss` so
;; `runtime/concurrency` stays strictly below `runtime/continuation` (zero cycle).
(defstruct %actor-effect-hooks
  (with-handlers with-tail-handlers perform resume tail-handler installed? reset-metrics current-epoch metrics)
  final: #t)

(def %actor-effect-hooks-box
  (make-atomic-box
    (make-%actor-effect-hooks
      (lambda (_ht _thunk _pn) (error "effect-handlers module not loaded"))
      (lambda (_ht _thunk _pn) (error "effect-handlers module not loaded"))
      (lambda (tag _payload)   (error "effect-handlers module not loaded" tag))
      (lambda (_ek _val)       (error "effect-handlers module not loaded"))
      (lambda (_fn)            (error "effect-handlers module not loaded"))
      (lambda (_tag) #f)
      (lambda () (void))
      (lambda () 0)
      (lambda () '()))))

(def (actor-continuation-lane-register-effect-handlers! (with-h : :procedure)
                                           (with-tail-h : :procedure)
                                           (perf : :procedure)
                                           (res : :procedure)
                                           (mk-tail : :procedure)
                                           (inst? : :procedure)
                                           (rst : :procedure)
                                           (cur-ep : :procedure)
                                           (metrics-fn : :procedure))
  => :void
  (atomic-box-set! %actor-effect-hooks-box
    (make-%actor-effect-hooks with-h with-tail-h perf res mk-tail inst? rst cur-ep metrics-fn)
    (memory-order release))
  (void))

(def (%effect-hooks) => %actor-effect-hooks
  (:- (atomic-box-ref %actor-effect-hooks-box (memory-order acquire))
      %actor-effect-hooks))

(def (actor-continuation-lane-effect-handler-installed? (tag : :symbol)) => :boolean
  (let ((h (%effect-hooks)))
    (not (not ((%actor-effect-hooks-installed? h) tag)))))

(def (actor-continuation-lane-effect-handler-metrics)
  ((%actor-effect-hooks-metrics (%effect-hooks))))

(def (actor-exec-with-effect-handlers (handler-table :~ hash-table?)
                                    (thunk : :procedure)
                                    (prompt-name : :symbol := 'kont-lane-c-effect))
  ((%actor-effect-hooks-with-handlers (%effect-hooks)) handler-table thunk prompt-name))

(def (actor-exec-with-tail-effect-handlers (handler-table :~ hash-table?)
                                         (thunk : :procedure)
                                         (prompt-name : :symbol := 'kont-lane-c-effect))
  ((%actor-effect-hooks-with-tail-handlers (%effect-hooks)) handler-table thunk prompt-name))

(def (actor-exec-record-lane-c-resume!) => :void
  (%lane-c-add! %lane-c-slot-resumes 1)
  (void))

(def (actor-exec-perform-effect! (tag : :symbol) payload)
  (%lane-c-add! %lane-c-slot-yields 1)
  (when (eq? tag 'mem-pressure)
    (%lane-c-add! %lane-c-slot-preempts 1))
  ((%actor-effect-hooks-perform (%effect-hooks)) tag payload))

(def (actor-exec-resume-effect! ek val)
  (%lane-c-add! %lane-c-slot-resumes 1)
  ((%actor-effect-hooks-resume (%effect-hooks)) ek val))

(def (actor-exec-tail-handler (fn : :procedure))
  ((%actor-effect-hooks-tail-handler (%effect-hooks))
    (lambda (payload)
      (let ((res (fn payload)))
        (%lane-c-add! %lane-c-slot-resumes 1)
        res))))

(def (%claim-actor-header! (fb : suspended-actor) (target : :fixnum) (require-clean? : :boolean))
  (let lp ()
    (let* ((cur (suspended-actor-header-word fb))
           (st  (cont-word-state cur)))
      (cond
       ((fx= st +ACTOR-CONT-CLONING+)
        (host-thread-yield!)
        (lp))
       ((not (fx= st +ACTOR-CONT-PENDING+))
        (values 'already-settled cur))
       ((and require-clean? (cont-word-dirty? cur))
        (values 'invalidated cur))
       (else
        (let* ((des  (cont-word-with-state cur target))
               (prev (:- (struct-atomic-cas! suspended-actor fb header cur des acquire-release)
                         :fixnum)))
          (if (fx= prev cur)
            (values 'ok des)
            (lp))))))))

;; Atomically invalidate a parked actor (`dirty = 1, gen + 1`) via 60-bit CAS.
(def (actor-exec-invalidate-actor! (actor : suspended-actor)) => :boolean
  (let lp ()
    => :boolean
    (let* ((cur (suspended-actor-header-word actor))
           (st  (cont-word-state cur)))
      (cond
       ((fx= st +ACTOR-CONT-CLONING+)
        (host-thread-yield!)
        (lp))
       ((not (fx= st +ACTOR-CONT-PENDING+)) #f)
       ((cont-word-dirty? cur) #t)
       (else
        (let* ((des  (cont-word-mark-dirty cur))
               (prev (:- (struct-atomic-cas! suspended-actor actor header cur des acquire-release)
                         :fixnum)))
          (if (fx= prev cur)
            (begin
              (%lane-c-add! %lane-c-slot-invalidations 1)
              #t)
            (lp))))))))

;; Atomically claim a clean parked actor (`PENDING & dirty=0 -> RESUMED`), scrub
;; inline GC roots, remove from scheduler queue, and resume with `val`.
;; Rejects resume fail-closed once `sched` has been closed.
(def (actor-exec-resume-actor! (sched : kont-actor-scheduler)
                             (actor : suspended-actor)
                             val)
  (if (actor-exec-continuation-scheduler-closed? sched)
    (begin
      (%lane-c-add! %lane-c-slot-closed-rejects 1)
      (values 'scheduler-closed #f))
    (let-values (((status _w) (%claim-actor-header! actor +ACTOR-CONT-RESUMED+ #t)))
      (cond
       ((eq? status 'ok)
        (let ((proc (:- (struct-atomic-swap! suspended-actor actor cont #f acquire-release)
                        :procedure)))
          (struct-atomic-set! suspended-actor actor promote #f release)
          (%remove-suspended-actor! sched actor)
          (%lane-c-add! %lane-c-slot-resumes 1)
          (let ((outcome (parameterize ((current-wave-actor-scheduler sched))
                           (proc val))))
            (values (car outcome) (cdr outcome)))))
       ((eq? status 'invalidated)
        (values 'invalidated #f))
       (else
        (values 'already-settled #f))))))

;; Atomically abort a pending actor (`PENDING -> ABORTED`, clean or dirty), scrub
;; inline GC roots, remove from queue, and drop affine resources in LIFO order.
(def (actor-exec-abort-actor! (sched : kont-actor-scheduler) (actor : suspended-actor))
  => :boolean
  (let-values (((status _w) (%claim-actor-header! actor +ACTOR-CONT-ABORTED+ #f)))
    (if (eq? status 'ok)
      (begin
        (struct-atomic-set! suspended-actor actor cont #f release)
        (struct-atomic-set! suspended-actor actor promote #f release)
        (%remove-suspended-actor! sched actor)
        (%lane-c-add! %lane-c-slot-aborts 1)
        (let ((rs (suspended-actor-resources actor)))
          (when (pair? rs)
            (let ((nd (drop-continuation-resources! rs)))
              (%lane-c-add! %lane-c-slot-res-drops nd))))
        #t)
      #f)))

;; Race-free COW multi-shot clone: verifies scheduler openness under `sc.mu`
;; before publishing `dup` and immediately disarms `rollback-rs?` on publish,
;; preventing both double-drops and post-close clone resource leaks.
(def (actor-exec-clone-actor! (sched : kont-actor-scheduler) (actor : suspended-actor))
  (if (actor-exec-continuation-scheduler-closed? sched)
    (begin
      (%lane-c-add! %lane-c-slot-closed-rejects 1)
      'scheduler-closed)
    (let-values (((status locked-w) (%claim-actor-header! actor +ACTOR-CONT-CLONING+ #t)))
      (cond
       ((eq? status 'invalidated) 'invalidated)
       ((not (eq? status 'ok)) 'already-settled)
       (else
        (let* ((lw (:- locked-w :fixnum))
               (orig-mode (cont-word-mode lw))
               (orig-ep   (cont-word-epoch lw))
               (rs        (suspended-actor-resources actor))
               (dem       (suspended-actor-demand actor))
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
                  (struct-atomic-fx-set! suspended-actor actor header
                                         (cont-word-promote-pending lw orig-mode)
                                         release)))
              (prev-eh e))
            (lambda ()
              (when (pair? rs)
                (clone-continuation-resources! rs)
                (set! rollback-rs? #t))
              (let ((promote-fn (struct-atomic-ref suspended-actor actor promote acquire))
                    (proc       (:- (struct-atomic-ref suspended-actor actor cont acquire)
                                    :procedure)))
                (when (procedure? promote-fn)
                  (promote-fn)
                  (struct-atomic-set! suspended-actor actor promote #f release))
                (using ((sc sched :- kont-actor-scheduler)
                        (fb actor :- suspended-actor))
                  (let* ((fid (:- (atomic-fxbox-fetch-add! sc.next-id 1 (memory-order acquire-release)) :fixnum))
                         (hdr (cont-word-pack +ACTOR-CONT-PENDING+ +CONT-MODE-MULTI-SHOT+ #f 0 orig-ep))
                         (dup (make-suspended-actor
                                fid fb.priority fb.reason fb.payload hdr proc #f rs dem))
                         (enq-st (%try-enqueue-suspended-actor! sched dup)))
                    (if (eq? enq-st 'ok)
                      (begin
                        ;; Disarm rollback strictly upon publish so concurrent abort
                        ;; of `dup` and parent cleanup can NEVER double-drop `rs`.
                        (set! rollback-rs? #f)
                        (%lane-c-add! %lane-c-slot-clones 1)
                        (struct-atomic-fx-set! suspended-actor actor header
                                               (cont-word-promote-pending lw +CONT-MODE-MULTI-SHOT+)
                                               release)
                        dup)
                      (begin
                        (when rollback-rs?
                          (set! rollback-rs? #f)
                          (when (pair? rs)
                            (let ((nd (drop-continuation-resources! rs)))
                              (%lane-c-add! %lane-c-slot-res-drops nd))))
                        (struct-atomic-fx-set! suspended-actor actor header
                                               (cont-word-promote-pending lw orig-mode)
                                               release)
                        enq-st)))))))))))))

;; Exact minimum pinned 44-bit QSBR epoch across all live parked actors in `sched`.
(def (actor-exec-actor-min-parked-epoch (sched : kont-actor-scheduler))
  (using (sc sched :- kont-actor-scheduler)
    (with-sched-lock sc.mu
      (let ((mn #f))
        (hash-for-each
          (lambda (_k q)
            (for-each
              (lambda (item)
                (let* ((fb (:- item suspended-actor))
                       (st (suspended-actor-state fb)))
                  (when (or (fx= st +ACTOR-CONT-PENDING+) (fx= st +ACTOR-CONT-CLONING+))
                    (let ((ep (suspended-actor-epoch fb)))
                      (set! mn (if mn (fxmin (:- mn :fixnum) ep) ep))))))
              (:- q :list)))
          sc.queues)
        mn))))

(def (%insert-actor-by-priority (f : suspended-actor) (xs : :list)) => :list
  (cond
    ((null? xs) (list f))
    ((using ((fa f :- suspended-actor)
             (fb (car xs) :- suspended-actor))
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
(def (actor-exec-drain-mem-preempted! (sched : kont-actor-scheduler)
                                    (pressure-level : :fixnum)
                                    (max-resume : :fixnum := 16))
  (if (or (fx>= pressure-level 2)
          (fx<= max-resume 0)
          (actor-exec-continuation-scheduler-closed? sched))
    (values 0 '())
    (using (sc sched :- kont-actor-scheduler)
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
              (let-values (((st res) (actor-exec-resume-actor! sched fb 'pressure-cleared)))
                (cond
                 ((eq? st 'scheduler-closed)
                  (values cnt (reverse outs)))
                 ((eq? st 'invalidated)
                  (when (actor-exec-abort-actor! sched fb)
                    (%lane-c-add! %lane-c-slot-dirty-drain-abort 1))
                  (rlp (cdr xs) cnt (cons (list fb 'invalidated #f) outs)))
                 ((eq? st 'already-settled)
                  (rlp (cdr xs) cnt (cons (list fb 'already-settled #f) outs)))
                 (else
                  (rlp (cdr xs) (fx+ cnt 1) (cons (list fb st res) outs))))))))))))

;; Exact-once atomic shutdown fence: closes `sched`, snapshots every remaining
;; parked actor under `sc.mu`, and deterministically aborts all of them outside
;; `sc.mu` so affine resources drop cleanly and QSBR epochs reach `#f`.
(def (actor-exec-continuation-scheduler-close! (sched : kont-actor-scheduler)) => :fixnum
  (using (sc sched :- kont-actor-scheduler)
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
              (let ((ok? (actor-exec-abort-actor! sched (:- (car xs) suspended-actor))))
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
  ((%actor-effect-hooks-reset-metrics (%effect-hooks)))
  (void))

(defstruct %actor-continuation-lane-impl () final: #t)

(defmethod {create-scheduler %actor-continuation-lane-impl}
  (lambda (_self name max-parked) (create-kont-actor-scheduler name max-parked)))
(defmethod {run-actor! %actor-continuation-lane-impl}
  (lambda (_self sched priority thunk) (actor-exec-run-actor! sched priority thunk)))
(defmethod {resume-actor! %actor-continuation-lane-impl}
  (lambda (_self sched actor val) (actor-exec-resume-actor! sched actor val)))
(defmethod {abort-actor! %actor-continuation-lane-impl}
  (lambda (_self sched actor) (actor-exec-abort-actor! sched actor)))
(defmethod {clone-actor! %actor-continuation-lane-impl}
  (lambda (_self sched actor) (actor-exec-clone-actor! sched actor)))
(defmethod {suspended-count %actor-continuation-lane-impl}
  (lambda (_self sched) (actor-exec-scheduler-suspended-count sched)))
(defmethod {close-scheduler! %actor-continuation-lane-impl}
  (lambda (_self sched) (actor-exec-continuation-scheduler-close! sched)))
(defmethod {metrics %actor-continuation-lane-impl}
  (lambda (_self) (actor-exec-continuation-metrics-alist)))

(def (make-actor-continuation-lane-iface)
  (ActorContinuationLaneIface (make-%actor-continuation-lane-impl)))
