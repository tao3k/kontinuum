;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Certified Delimited-Continuation Algebraic
;;; Effect Handler Core (`runtime/continuation/features/effect-handlers/handlers.ss`, architectural contract + architectural contract §3.6).
;;;
;;; Integrated continuation & atomic epoch design (`ContinuationEpochHeaderSafety.lean`):
;;;   - Single inline 60-bit atomic header slot via compile-time MOP
;;;     `struct-atomic-cas!` / `struct-atomic-ref` / `struct-atomic-fx-set!`
;;;     (ZERO extra `AtomicFxBox` / `box` heap allocations per capture!):
;;;       `state:2 | mode:1 | dirty:1 | gen:12 | epoch:44`
;;;     with bit-16 epoch parity to `contract` `moe-strata-cache.ss` (`#xFFFFFFFFFFF`).
;;;   - ABA-free `PENDING -> CLONING -> PENDING(gen+1)` and zero-TOCTOU atomic
;;;     async invalidation (`invalidate-effect-k!` sets `dirty=1, gen+1`;
;;;     `resume-effect-k!` & `clone-effect-k!` refuse `dirty=1` inside the SAME CAS).
;;;   - Clone-before-promote (`clone-continuation-resources!` runs BEFORE
;;;     `promote-one-shot-continuation!`, preserving `'one-shot` on failure).
;;;   - All 4 formally verified prompt specialization modes (`tail / abort /
;;;     one-shot / multi-shot COW`); `'fast-abort` uses delimited
;;;     `call-with-control-prompt` + `with-exception-handler` (NOT `with-catch`),
;;;     eliminating nested multi-shot `call/cc` time-travel (`Lean Thm 8`).
;;;   - Tri-domain QSBR epoch pinning (`with-continuation-epoch`) and automatic
;;;     sharded registry attachment (`with-continuation-registry`, `park-effect-k!`).
;;;
;;; Typed AOT hot-path module: ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/prompt-compiler
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
                 actor-continuation-lane-register-effect-handlers!) (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export +EFFECT-K-PENDING+
        +EFFECT-K-RESUMED+
        +EFFECT-K-ABORTED+
        +EFFECT-K-CLONING+
        (struct-out effect-continuation)
        (struct-out tail-effect-handler)
        (struct-out abort-effect-handler)
        (struct-out linear-park-effect-handler)
        effect-continuation-header-word
        effect-continuation-state
        effect-continuation-mode
        effect-continuation-dirty?
        effect-continuation-gen
        effect-continuation-epoch
        effect-continuation-live-cont
        effect-continuation-active-promote
        current-continuation-epoch
        with-continuation-epoch
        current-continuation-registry
        default-continuation-registry
        with-continuation-registry
        park-effect-k!
        detach-effect-k-epoch-pin!
        reattach-effect-k-epoch-pin!
        invalidate-effect-k!
        resume-effect-k!
        abort-effect-k!
        clone-effect-k!
        try-clone-effect-k!
        fork-effect-k!
        make-effect-handler-table
        extend-effect-handler-table
        effect-handler-installed?
        with-effect-handlers
        with-effect-handlers/kind
        perform!
        try-perform!
        reset-effect-handler-metrics!
        effect-handler-metrics
        default-effect-handlers-telemetry-sink
        EffectHandlersTelemetryCollector.
        ;; Re-export unified atomic/barrier/resource/demand/registry/compiler core:
        (import: :tao3k/kontinuum/std/ops/atomic-cell-ops)
        (struct-out commit-barrier-error)
        with-cleanup-fast
        with-commit-barrier
        current-commit-barrier-depth
        (import: :tao3k/kontinuum/runtime/concurrency/continuation-core)
        (import: :tao3k/kontinuum/runtime/concurrency/continuation-registry)
        (import: :tao3k/kontinuum/runtime/concurrency/prompt-compiler) effect-handlers-fault-count reset-effect-handlers-fault-count!)
(def *effect-handlers-fault-count* (make-atomic-fxbox 0)) (def (effect-handlers-fault-count) => :fixnum (atomic-fxbox-ref *effect-handlers-fault-count* (memory-order acquire)))
(def (reset-effect-handlers-fault-count!) => :void (atomic-fxbox-set! *effect-handlers-fault-count* 0 (memory-order release)) (void)) (def (%effect-handlers-record-fault! _e) (atomic-fxbox-fetch-add! *effect-handlers-fault-count* 1 (memory-order relaxed)) (void))

;; Lock-free 4-state linearizable continuation states (bits [0..1] of 60-bit header):
(def +EFFECT-K-PENDING+ +CONT-STATE-PENDING+)
(def +EFFECT-K-RESUMED+ +CONT-STATE-RESUMED+)
(def +EFFECT-K-ABORTED+ +CONT-STATE-ABORTED+)
(def +EFFECT-K-CLONING+ +CONT-STATE-CLONING+)

;; Dynamic parameters for active effect stack, 44-bit QSBR epoch, and optional parked registry.
(def %active-effect-stack         (make-parameter '()))
(def %current-continuation-epoch  (make-parameter 0))
(def %current-continuation-reg    (make-parameter #f))
(def %default-continuation-reg    (make-parked-continuation-registry))
(def %current-branch-id           (make-parameter #f))

;; Compiled 128B cache-line-isolated `still` telemetry sink (zero loose heap boxes).
(def default-effect-handlers-telemetry-sink
  (make-still-telemetry-sink
    16
    '(effect-prompts-installed
      effect-dispatches
      effect-resumes
      effect-aborts
      effect-double-rejected
      effect-multishot-clones
      effect-barrier-rejections
      effect-resource-clones
      effect-resource-drops
      effect-opaque-captures
      effect-uncloneable-rejections
      effect-invalidations
      effect-stale-resume-rejected
      effect-fast-abort-prompts
      effect-static-prompts)))

(.def (EffectHandlersTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'effect-handlers-telemetry
  implementation-name: 'still-slab-backed-certified-effect-handlers-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-effect-handlers-telemetry-sink)

(def +eh-slot-prompts+       0)
(def +eh-slot-dispatches+    1)
(def +eh-slot-resumes+       2)
(def +eh-slot-aborts+        3)
(def +eh-slot-double-rej+    4)
(def +eh-slot-clones+        5)
(def +eh-slot-barrier-rej+   6)
(def +eh-slot-res-clones+    7)
(def +eh-slot-res-drops+     8)
(def +eh-slot-opaque+        9)
(def +eh-slot-uncloneable+  10)
(def +eh-slot-invalidations+ 11)
(def +eh-slot-stale-rej+    12)
(def +eh-slot-fast-abort+   13)
(def +eh-slot-static+       14)

(def (%eh-add! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! default-effect-handlers-telemetry-sink slot delta)
  (void))

(def (%eh-sum (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-effect-handlers-telemetry-sink slot)))
    s))

(def (reset-effect-handler-metrics!) => :void
  (telemetry-sink-reset! default-effect-handlers-telemetry-sink)
  (void))

(def (effect-handler-metrics)
  (hash ("prompts_installed"      (%eh-sum +eh-slot-prompts+))
        ("effect_dispatches"      (%eh-sum +eh-slot-dispatches+))
        ("effect_resumes"         (%eh-sum +eh-slot-resumes+))
        ("effect_aborts"          (%eh-sum +eh-slot-aborts+))
        ("double_resume_rejected" (%eh-sum +eh-slot-double-rej+))
        ("multishot_clones"       (%eh-sum +eh-slot-clones+))
        ("barrier_rejections"     (%eh-sum +eh-slot-barrier-rej+))
        ("resource_clones"        (%eh-sum +eh-slot-res-clones+))
        ("resource_drops"         (%eh-sum +eh-slot-res-drops+))
        ("opaque_captures"        (%eh-sum +eh-slot-opaque+))
        ("uncloneable_rejections" (%eh-sum +eh-slot-uncloneable+))
        ("invalidations"          (%eh-sum +eh-slot-invalidations+))
        ("stale_resume_rejected"  (%eh-sum +eh-slot-stale-rej+))
        ("fast_abort_prompts"     (%eh-sum +eh-slot-fast-abort+))
        ("static_prompts"         (%eh-sum +eh-slot-static+))))

;; Single-allocation atomic continuation record:
;;   `header`  : inline 60-bit atomic fixnum (`state:2|mode:1|dirty:1|gen:12|epoch:44`)
;;   `cont`    : inline GC-barriered atomic slot (procedure or `#f` once settled)
;;   `promote` : inline GC-barriered atomic slot (promote thunk or `#f`)
;;   `reg-entry`: optional `parked-cont-entry` / `(cons reg id)` for instant unpin on settle
(defstruct effect-continuation
  (header
   cont
   promote
   (resources : :list)
   (demand    : frame-demand-descriptor)
   reg-link)
  final: #t
  id: tao3k/kontinuum#effect-continuation)

;; Koka-style zero-capture tail-resumptive handler wrapper: `(fn payload) -> value`.
(defstruct tail-effect-handler
  ((fn : :procedure))
  final: #t
  id: tao3k/kontinuum#tail-effect-handler)

;; Zero-capture abort-only handler wrapper `(fn payload) -> value`.
;; Guarded against crossing `with-commit-barrier` (closes exception bypass!).
(defstruct abort-effect-handler
  ((fn : :procedure))
  final: #t
  id: tao3k/kontinuum#abort-effect-handler)

;; Zero-capture green-thread parked one-shot handler wrapper `(fn payload ek) -> value`.
;; Uses the live Gambit green thread's own call stack as the delimited continuation
;; (0 `:std/control` stack capture, 0 stop-the-world GC!) while STILL creating and
;; parking a 60-bit atomic `effect-continuation` in `continuation-registry` for
;; identical zero-TOCTOU CAS invalidation/resume/abort and fail-closed uncloneability.
(defstruct linear-park-effect-handler
  ((fn : :procedure))
  final: #t
  id: tao3k/kontinuum#linear-park-effect-handler)

(defstruct %abort-effect-escape
  (token
   payload
   (handler : abort-effect-handler))
  final: #t)

(defstruct %rethrow-effect-escape
  (exn)
  final: #t)

(def (current-continuation-epoch) => :fixnum
  (:- (%current-continuation-epoch) :fixnum))

(def (with-continuation-epoch (epoch : :fixnum) (thunk : :procedure))
  (parameterize ((%current-continuation-epoch (fxand (fxmax 0 epoch) +CONT-EPOCH-MASK+)))
    (thunk)))

(def (current-continuation-registry)
  (%current-continuation-reg))

(def (default-continuation-registry) => continuation-registry
  %default-continuation-reg)

(def (with-continuation-registry (reg : continuation-registry)
                                 (thunk : :procedure)
                                 (branch-id #f))
  (parameterize ((%current-continuation-reg reg)
                 (%current-branch-id branch-id))
    (thunk)))

(def (effect-continuation-header-word (ek : effect-continuation)) => :fixnum
  (:- (struct-atomic-ref effect-continuation ek header acquire) :fixnum))

(def (effect-continuation-state (ek : effect-continuation)) => :fixnum
  (cont-word-state (effect-continuation-header-word ek)))

(def (effect-continuation-mode (ek : effect-continuation)) => :symbol
  (if (fx= (cont-word-mode (effect-continuation-header-word ek)) +CONT-MODE-MULTI-SHOT+)
    'multi-shot
    'one-shot))

(def (effect-continuation-dirty? (ek : effect-continuation)) => :boolean
  (cont-word-dirty? (effect-continuation-header-word ek)))

(def (effect-continuation-gen (ek : effect-continuation)) => :fixnum
  (cont-word-gen (effect-continuation-header-word ek)))

(def (effect-continuation-epoch (ek : effect-continuation)) => :fixnum
  (cont-word-epoch (effect-continuation-header-word ek)))

(def (effect-continuation-live-cont (ek : effect-continuation))
  (struct-atomic-ref effect-continuation ek cont acquire))

(def (effect-continuation-active-promote (ek : effect-continuation))
  (struct-atomic-ref effect-continuation ek promote acquire))

(def (%detach-reg-link! (ek : effect-continuation)) => :void
  (let ((lnk (struct-atomic-swap! effect-continuation ek reg-link #f acquire-release)))
    (when (pair? lnk)
      (registry-unregister! (:- (car lnk) continuation-registry) (:- (cdr lnk) :fixnum))))
  (void))

;;; Register `ek` explicitly into `reg` for tri-domain QSBR epoch pinning &
;;; zero-resume bi-temporal demand invalidation. Automatically unregisters on
;;; `resume-effect-k!` or `abort-effect-k!`.
(def (park-effect-k! (reg : continuation-registry)
                     (ek : effect-continuation)
                     (branch-id #f)
                     (rewinds-used : :fixnum := 0)
                     (max-rewinds : :fixnum := 3)
                     (capture-kt : :fixnum := -1)
                     (wake-fn #f)
                     (pin-epoch? : :boolean := #t))
  => parked-cont-entry
  (let ((entry (registry-register!
                 reg
                 branch-id
                 (effect-continuation-epoch ek)
                 (effect-continuation-demand ek)
                 (lambda () (effect-continuation-state ek))
                 (lambda () (invalidate-effect-k! ek))
                 (lambda () (abort-effect-k! ek))
                 rewinds-used
                 max-rewinds
                 capture-kt
                 wake-fn
                 pin-epoch?)))
    ;; Atomically swap `reg-link` and detach any prior registration so double-park never leaks pins!
    (let ((prev-lnk (struct-atomic-swap! effect-continuation ek reg-link
                                         (cons reg (parked-cont-entry-id entry))
                                         acquire-release)))
      (when (pair? prev-lnk)
        (registry-unregister! (:- (car prev-lnk) continuation-registry) (:- (cdr prev-lnk) :fixnum))))
    ;; If settled concurrently during registration, detach immediately so pin never lingers.
    (let ((st (effect-continuation-state ek)))
      (unless (or (fx= st +EFFECT-K-PENDING+) (fx= st +EFFECT-K-CLONING+))
        (%detach-reg-link! ek)))
    entry))

;;; Detach `ek`'s 44-bit QSBR epoch pin (`HOT/WARM-PINNED -> WATCH-ONLY`) so a
;;; long-wait actor (> 10 ms tool call / remote wait) stops blocking MoE slab
;;; reclamation while keeping its inverted demand watch active (`formal contract`).
(def (detach-effect-k-epoch-pin! (ek : effect-continuation)) => :boolean
  (let ((lnk (struct-atomic-ref effect-continuation ek reg-link acquire)))
    (and (pair? lnk)
         (registry-detach-epoch-pin!
           (:- (car lnk) continuation-registry)
           (:- (cdr lnk) :fixnum)))))

;;; Re-attach a fresh 44-bit QSBR epoch pin (`WATCH-ONLY -> WARM-PINNED`) when
;;; a long-wait actor wakes up before dereferencing MoE slabs (`formal contract`).
;;; Rejects dirty/settled continuations and non-monotonic backward epochs,
;;; and updates `ek.header` 44-bit epoch atomically in lockstep with the registry pin.
(def (reattach-effect-k-epoch-pin! (ek : effect-continuation)
                                   (new-epoch : :fixnum := -1))
  => :boolean
  (let* ((lnk (struct-atomic-ref effect-continuation ek reg-link acquire))
         (ep  (fxand (fxmax 0 (if (fx>= new-epoch 0) new-epoch (current-continuation-epoch)))
                     +CONT-EPOCH-MASK+)))
    (if (not (pair? lnk))
      #f
      (let lp ()
        => :boolean
        (let* ((cur (effect-continuation-header-word ek))
               (st  (cont-word-state cur))
               (cep (cont-word-epoch cur)))
          (cond
           ((fx= st +EFFECT-K-CLONING+)
            (host-thread-yield!)
            (lp))
           ((or (not (fx= st +EFFECT-K-PENDING+))
                (cont-word-dirty? cur)
                (fx< ep cep))
            #f)
           (else
            (let* ((des  (cont-word-pack +EFFECT-K-PENDING+ (cont-word-mode cur) #f
                                         (cont-word-next-gen cur) ep))
                   (prev (:- (struct-atomic-cas! effect-continuation ek header cur des acquire-release)
                             :fixnum)))
              (if (fx= prev cur)
                (registry-reattach-epoch-pin!
                  (:- (car lnk) continuation-registry)
                  (:- (cdr lnk) :fixnum)
                  ep)
                (lp))))))))))

;;; Lock-free async invalidation (`dirty = 1, gen + 1` in ONE 60-bit CAS!).
;;; Spins briefly if `ek` is mid-`CLONING`. Returns `#t` iff marked dirty while `PENDING`.
(def (invalidate-effect-k! (ek : effect-continuation)) => :boolean
  (let lp ()
    => :boolean
    (let* ((cur (effect-continuation-header-word ek))
           (st  (cont-word-state cur)))
      (cond
       ((fx= st +EFFECT-K-CLONING+)
        (host-thread-yield!)
        (lp))
       ((not (fx= st +EFFECT-K-PENDING+))
        #f)
       ((cont-word-dirty? cur)
        #t) ;; already invalidated while PENDING
       (else
        (let* ((des  (cont-word-mark-dirty cur))
               (prev (:- (struct-atomic-cas! effect-continuation ek header cur des acquire-release)
                         :fixnum)))
          (if (fx= prev cur)
            (begin
              (%eh-add! +eh-slot-invalidations+ 1)
              #t)
            (lp))))))))

;; Atomically claim `PENDING -> target-state` on the single 60-bit header word.
;; When `require-clean?` is `#t`, rejects `dirty = 1` INSIDE THE SAME CAS (`'invalidated`),
;; eliminating split check-then-CAS TOCTOU (`ContinuationEpochHeaderSafety.lean` Thm 2).
;; Returns `(values status-sym claimed-word)` where `status-sym` is
;; `'ok | 'invalidated | 'already-settled`.
(def (%claim-header! (ek : effect-continuation) (target : :fixnum) (require-clean? : :boolean))
  (let lp ()
    (let* ((cur (effect-continuation-header-word ek))
           (st  (cont-word-state cur)))
      (cond
       ((fx= st +EFFECT-K-CLONING+)
        (host-thread-yield!)
        (lp))
       ((not (fx= st +EFFECT-K-PENDING+))
        (values 'already-settled cur))
       ((and require-clean? (cont-word-dirty? cur))
        (values 'invalidated cur))
       (else
        (let* ((des  (cont-word-with-state cur target))
               (prev (:- (struct-atomic-cas! effect-continuation ek header cur des acquire-release)
                         :fixnum)))
          (if (fx= prev cur)
            (values 'ok des)
            (lp))))))))

;;; Atomically claim clean `ek` (`PENDING & dirty=0 -> RESUMED`), clear inline GC
;;; slots, release parked QSBR pin, and resume with `val` (0 `clone-fn` calls!).
;;; Returns `'invalidated` if asynchronously retracted, or `'already-settled`.
(def (resume-effect-k! (ek : effect-continuation) val)
  (let-values (((status _w) (%claim-header! ek +EFFECT-K-RESUMED+ #t)))
    (cond
     ((eq? status 'ok)
      (let ((proc (:- (struct-atomic-swap! effect-continuation ek cont #f acquire-release)
                      :procedure)))
        (struct-atomic-set! effect-continuation ek promote #f release)
        (%detach-reg-link! ek)
        (%eh-add! +eh-slot-resumes+ 1)
        (proc val)))
     ((eq? status 'invalidated)
      (%eh-add! +eh-slot-stale-rej+ 1)
      'invalidated)
     (else
      (%eh-add! +eh-slot-double-rej+ 1)
      'already-settled))))

;;; Atomically abort a pending continuation (clean OR invalidated: `PENDING -> ABORTED`),
;;; clear inline GC slots, release parked QSBR epoch pin, and drop every owned affine
;;; resource in LIFO order EXACTLY ONCE.
(def (abort-effect-k! (ek : effect-continuation)) => :boolean
  (let-values (((status _w) (%claim-header! ek +EFFECT-K-ABORTED+ #f)))
    (if (eq? status 'ok)
      (begin
        (struct-atomic-set! effect-continuation ek cont #f release)
        (struct-atomic-set! effect-continuation ek promote #f release)
        (%detach-reg-link! ek)
        (%eh-add! +eh-slot-aborts+ 1)
        (let ((rs (effect-continuation-resources ek)))
          (when (pair? rs)
            (let ((nd (drop-continuation-resources! rs)))
              (%eh-add! +eh-slot-res-drops+ nd))))
        #t)
      #f)))

;;; Linearizable COW `multi-shot` clone (`ContinuationEpochHeaderSafety.lean` Thms 2 & 4):
;;;   - Rejects `dirty = 1` atomically (`'invalidated`) so stale continuations cannot multiply.
;;;   - Clones affine resources FIRST (with LIFO rollback on partial error!) and promotes
;;;     `:std/control` one-shot continuation ONLY AFTER resource cloning succeeds —
;;;     preserving `'one-shot` mode on failure!
;;;   - Unlocks `CLONING -> PENDING(mode=MULTI-SHOT, gen+1)` with `release` ordering.
;;;   - If `ek` is attached to a registry, automatically parks the clone in the same
;;;     registry with the same pinned 44-bit QSBR epoch (`contract x contract` safety!).
(def (clone-effect-k! (ek : effect-continuation))
  (let-values (((status locked-w) (%claim-header! ek +EFFECT-K-CLONING+ #t)))
    (cond
     ((eq? status 'invalidated)
      (%eh-add! +eh-slot-stale-rej+ 1)
      'invalidated)
     ((not (eq? status 'ok))
      (%eh-add! +eh-slot-double-rej+ 1)
      'already-settled)
     (else
      (let* ((lw (:- locked-w :fixnum))
             (orig-mode (cont-word-mode lw))
             (orig-ep   (cont-word-epoch lw))
             (rs        (effect-continuation-resources ek))
             (dem       (effect-continuation-demand ek))
             (cloned-rs? #f)
             (promoted?  #f)
             (prev-eh    (current-exception-handler)))
        (with-exception-handler
          (lambda (e)
            (with-exception-handler prev-eh
              (lambda ()
                (when cloned-rs?
                  (with-catch %effect-handlers-record-fault! (lambda () (drop-continuation-resources! rs))))
                ;; Restore `PENDING` preserving actual post-promotion mode and bumping `gen`.
                (struct-atomic-fx-set! effect-continuation ek header
                                       (cont-word-promote-pending
                                         lw (if promoted? +CONT-MODE-MULTI-SHOT+ orig-mode))
                                       release)
                (when (continuation-clone-error? e)
                  (%eh-add! +eh-slot-uncloneable+ 1))))
            (prev-eh e))
          (lambda ()
            ;; 1. Fail-closed linear check + clone resources BEFORE promoting continuation!
            (when (pair? rs)
              (let ((nc (clone-continuation-resources! rs)))
                (set! cloned-rs? #t)
                (%eh-add! +eh-slot-res-clones+ nc)))
            ;; 2. Promote native `:std/control` continuation to COW multi-shot.
            (let ((promote-fn (struct-atomic-ref effect-continuation ek promote acquire))
                  (proc       (:- (struct-atomic-ref effect-continuation ek cont acquire)
                                  :procedure)))
              (when (procedure? promote-fn)
                (promote-fn)
                (set! promoted? #t)
                (struct-atomic-set! effect-continuation ek promote #f release))
              ;; 3. Materialize independent clone preserving live QSBR pin state:
              ;;    never resurrect a reclaimed epoch pin when cloning a WATCH-ONLY continuation!
              (let ((lnk (struct-atomic-ref effect-continuation ek reg-link acquire)))
                (let-values (((pin-dup? eff-ep)
                              (if (pair? lnk)
                                (let-values (((p? cep)
                                              (registry-entry-pin-info
                                                (:- (car lnk) continuation-registry)
                                                (:- (cdr lnk) :fixnum))))
                                  (values p? (if (fx>= cep 0) (fxmax orig-ep cep) orig-ep)))
                                (values #f orig-ep))))
                  (let* ((dup-hdr (cont-word-pack +EFFECT-K-PENDING+ +CONT-MODE-MULTI-SHOT+ #f 0 eff-ep))
                         (dup     (make-effect-continuation dup-hdr proc #f rs dem #f)))
                    (when (pair? lnk)
                      (park-effect-k! (:- (car lnk) continuation-registry) dup (%current-branch-id)
                                      0 3 -1 #f pin-dup?))
                    (%eh-add! +eh-slot-clones+ 1)
                    ;; 4. Release `CLONING -> PENDING(mode=MULTI-SHOT, gen+1)` (`release` fence!).
                    (struct-atomic-fx-set! effect-continuation ek header
                                           (cont-word-promote-pending lw +CONT-MODE-MULTI-SHOT+)
                                           release)
                    dup)))))))))))

;;; Non-throwing variant of `clone-effect-k!`: returns fresh `effect-continuation`,
;;; `'already-settled`, `'invalidated`, or `'uncloneable-resource`.
(def (try-clone-effect-k! (ek : effect-continuation))
  (with-catch
    (lambda (e)
      (if (continuation-clone-error? e)
        'uncloneable-resource
        (raise e)))
    (lambda () (clone-effect-k! ek))))

;;; Fork `ek` into `n >= 1` independent COW continuations `(ek dup1 ... dup_{n-1})`.
;;; `n = 1` performs zero clones (exact one-shot fast path).
;;; Rolls back all freshly created clones via `abort-effect-k!` on error.
(def (fork-effect-k! (ek : effect-continuation) (n : :fixnum))
  => :list
  (cond
   ((fx<= n 0) '())
   ((fx= n 1) (list ek))
   (else
    (let lp ((i 1 :- :fixnum) (dups '() :- :list))
      => :list
      (if (fx>= i n)
        (cons ek (reverse dups))
        (let ((d (with-catch
                   (lambda (e)
                     (for-each abort-effect-k! dups)
                     (raise e))
                   (lambda () (clone-effect-k! ek)))))
          (if (effect-continuation? d)
            (lp (fx+ i 1) (cons d dups))
            (begin
              (for-each abort-effect-k! dups)
              (error "Cannot fork non-live or invalidated effect continuation" d)
              '()))))))))

(def (%valid-handler-entry x)
  (if (or (tail-effect-handler? x) (abort-effect-handler? x)
          (linear-park-effect-handler? x) (procedure? x))
    x
    (error "effect handler entry must be procedure, tail, abort, or linear-park handler" x)))

(def (make-effect-handler-table . bindings)
  (let ((ht (make-hash-table-eq)))
    (for-each
      (lambda (b)
        (hash-put! ht (:- (car b) :symbol) (%valid-handler-entry (cdr b))))
      bindings)
    ht))

(def (extend-effect-handler-table (base :~ hash-table?) . bindings)
  (let ((ht (make-hash-table-eq)))
    (hash-for-each (lambda (k v) (hash-put! ht k v)) base)
    (for-each
      (lambda (b)
        (hash-put! ht (:- (car b) :symbol) (%valid-handler-entry (cdr b))))
      bindings)
    ht))

;; Returns 'tail (all tail-effect-handler), 'fast-abort (tail + abort only), or 'full.
(def (%table-dispatch-kind (ht :~ hash-table?)) => :symbol
  (let ((has-abort? #f)
        (has-full? #f))
    (hash-for-each
      (lambda (_k v)
        (cond
         ((or (tail-effect-handler? v) (linear-park-effect-handler? v)) (void))
         ((abort-effect-handler? v) (set! has-abort? #t))
         (else (set! has-full? #t))))
      ht)
    (cond
     (has-full? 'full)
     (has-abort? 'fast-abort)
     (else 'tail))))

(def (%lookup-effect-frame (tag : :symbol))
  (let lp ((frames (%active-effect-stack)))
    (if (null? frames)
      (values #f #f '())
      (let* ((frame (car frames))
             (tok   (vector-ref frame 0))
             (ht    (vector-ref frame 1))
             (fn    (hash-get ht tag)))
        (if (or (tail-effect-handler? fn) (abort-effect-handler? fn)
                (linear-park-effect-handler? fn) (procedure? fn))
          (values tok fn (cdr frames))
          (lp (cdr frames)))))))

(def (%assert-no-commit-barrier-crossed! tok (op : :symbol) (tag : :symbol)) => :void
  (let ((reason (find-crossed-commit-barrier tok)))
    (when reason
      (%eh-add! +eh-slot-barrier-rej+ 1)
      (raise (make-commit-barrier-error (:- reason :symbol) op tag))))
  (void))

(def (%invoke-tail-handler (th : tail-effect-handler) payload outer-frames)
  (%eh-add! +eh-slot-dispatches+ 1)
  (let ((res (parameterize ((%active-effect-stack outer-frames))
               ((tail-effect-handler-fn th) payload))))
    (%eh-add! +eh-slot-resumes+ 1)
    res))

(def (%invoke-abort-handler tok (tag : :symbol) (ah : abort-effect-handler) payload)
  (%assert-no-commit-barrier-crossed! tok 'abort tag)
  (%eh-add! +eh-slot-dispatches+ 1)
  (raise (make-%abort-effect-escape tok payload ah)))

(def (%linear-park-uncloneable)
  (raise (make-continuation-clone-error 'uncloneable-linear-park 'linear-park-stack)))

(def (%invoke-linear-park-handler tok (tag : :symbol) (lh : linear-park-effect-handler) payload outer-frames)
  (when tok (%assert-no-commit-barrier-crossed! tok 'shift tag))
  (let* ((reg    (%current-continuation-reg))
         (cap-kt (if (continuation-registry? reg) (registry-kt-epoch reg) -1))
         (cap-ep (current-continuation-epoch))
         (cap-br (%current-branch-id))
         (res-id (if tok (capture-continuation-resources tok) '()))
         (demand (capture-frame-demand-descriptor tok res-id))
         (hdr    (cont-word-pack +EFFECT-K-PENDING+ +CONT-MODE-ONE-SHOT+ #f 0 cap-ep))
         (ek     (make-effect-continuation hdr (lambda (v) v) %linear-park-uncloneable '() demand #f)))
    (when (frame-demand-descriptor-opaque-top? demand)
      (%eh-add! +eh-slot-opaque+ 1))
    (when (continuation-registry? reg)
      (park-effect-k! reg ek cap-br 0 3 cap-kt))
    (%eh-add! +eh-slot-dispatches+ 1)
    (parameterize ((%active-effect-stack outer-frames))
      ((linear-park-effect-handler-fn lh) payload ek))))

(def (%invoke-shift-handler tok (tag : :symbol) handler payload)
  (%assert-no-commit-barrier-crossed! tok 'shift tag)
  (let* ((reg       (%current-continuation-reg))
         (cap-kt    (if (continuation-registry? reg) (registry-kt-epoch reg) -1))
         (cap-ep    (current-continuation-epoch))
         (cap-br    (%current-branch-id))
         (resources (capture-continuation-resources tok))
         (demand    (capture-frame-demand-descriptor tok resources)))
    (when (frame-demand-descriptor-opaque-top? demand)
      (%eh-add! +eh-slot-opaque+ 1))
    (shift-one-shot-to-control-prompt
      tok
      (lambda (k promote-fn)
        (vector tag payload k handler promote-fn resources demand cap-ep reg cap-kt cap-br)))))

(def (effect-handler-installed? (tag : :symbol)) => :boolean
  (let-values (((_tok fn _outer) (%lookup-effect-frame tag)))
    (and fn #t)))

;;; Install a deep algebraic effect handler boundary with a PRE-COMPUTED
;;; static dispatch `kind` (`'tail | 'fast-abort | 'full`), skipping runtime
;;; hash-table classification (target of compile-time `with-certified-effects`!).
(def (with-effect-handlers/kind (kind : :symbol)
                                (handler-table :~ hash-table?)
                                (thunk : :procedure)
                                (prompt-name : :symbol := 'kont-effect-prompt)
                                (from-static? : :boolean := #f))
  (%eh-add! +eh-slot-prompts+ 1)
  (when from-static?
    (%eh-add! +eh-slot-static+ 1))
  (cond
   ((eq? kind 'tail)
    (parameterize ((%active-effect-stack
                     (cons (vector #f handler-table) (%active-effect-stack))))
      (thunk)))
   ((eq? kind 'fast-abort)
    ;; Delimited `call-with-control-prompt` (NOT `with-catch`!) so a `'fast-abort`
    ;; nested inside a resumed multi-shot outer continuation NEVER time-travels
    ;; back to the dead original call site (`ContinuationEpochHeaderSafety.lean` Thm 8).
    (%eh-add! +eh-slot-fast-abort+ 1)
    (let ((abort-tok (make-prompt-token prompt-name)))
      (call-with-control-prompt
        abort-tok
        (lambda ()
          (with-exception-handler
            (lambda (ex)
              (if (and (%abort-effect-escape? ex)
                       (eq? (%abort-effect-escape-token ex) abort-tok))
                (abort-to-control-prompt abort-tok ex)
                (abort-to-control-prompt abort-tok (make-%rethrow-effect-escape ex))))
            (lambda ()
              (with-commit-barrier-sentinel
                abort-tok
                (lambda ()
                  (parameterize ((%active-effect-stack
                                   (cons (vector abort-tok handler-table) (%active-effect-stack))))
                    (thunk)))))))
        (lambda (msg)
          (cond
           ((%abort-effect-escape? msg)
            (%eh-add! +eh-slot-aborts+ 1)
            ((abort-effect-handler-fn (%abort-effect-escape-handler msg))
             (%abort-effect-escape-payload msg)))
           ((%rethrow-effect-escape? msg)
            (raise (%rethrow-effect-escape-exn msg)))
           (else msg))))))
   (else
    (let ((token (make-prompt-token prompt-name)))
      (call-with-control-prompt
        token
        (lambda ()
          (with-exception-handler
            (lambda (ex)
              (if (and (%abort-effect-escape? ex)
                       (eq? (%abort-effect-escape-token ex) token))
                (abort-to-control-prompt token ex)
                (abort-to-control-prompt token (make-%rethrow-effect-escape ex))))
            (lambda ()
              (with-commit-barrier-sentinel
                token
                (lambda ()
                  (with-resource-sentinel
                    token
                    (lambda ()
                      (with-demand-sentinel
                        token
                        (lambda ()
                          (parameterize ((%active-effect-stack
                                           (cons (vector token handler-table) (%active-effect-stack))))
                            (thunk)))))))))))
        (lambda (msg)
          (cond
           ((%abort-effect-escape? msg)
            (%eh-add! +eh-slot-aborts+ 1)
            ((abort-effect-handler-fn (%abort-effect-escape-handler msg))
             (%abort-effect-escape-payload msg)))
           ((%rethrow-effect-escape? msg)
            (raise (%rethrow-effect-escape-exn msg)))
           (else
            (let* ((payload    (vector-ref msg 1))
                   (k          (:- (vector-ref msg 2) :procedure))
                   (handler    (:- (vector-ref msg 3) :procedure))
                   (promote-fn (vector-ref msg 4))
                   (resources  (:- (vector-ref msg 5) :list))
                   (demand     (:- (vector-ref msg 6) frame-demand-descriptor))
                   (cap-ep     (:- (vector-ref msg 7) :fixnum))
                   (cap-reg    (vector-ref msg 8))
                   (cap-kt     (:- (vector-ref msg 9) :fixnum))
                   (cap-br     (vector-ref msg 10))
                   (hdr        (cont-word-pack +EFFECT-K-PENDING+ +CONT-MODE-ONE-SHOT+ #f 0 cap-ep))
                   (ek         (make-effect-continuation hdr k promote-fn resources demand #f)))
              (when (continuation-registry? cap-reg)
                (park-effect-k! cap-reg ek cap-br 0 3 cap-kt))
              (%eh-add! +eh-slot-dispatches+ 1)
              (handler payload ek))))))))))

(def (with-effect-handlers (handler-table :~ hash-table?)
                           (thunk : :procedure)
                           (prompt-name : :symbol := 'kont-effect-prompt))
  (with-effect-handlers/kind (%table-dispatch-kind handler-table) handler-table thunk prompt-name #f))

(def (%dispatch-effect (tag : :symbol) payload (on-missing : :procedure))
  (let-values (((tok handler outer) (%lookup-effect-frame tag)))
    (cond
     ((tail-effect-handler? handler) (%invoke-tail-handler handler payload outer))
     ((linear-park-effect-handler? handler) (%invoke-linear-park-handler tok tag handler payload outer))
     ((abort-effect-handler? handler) (%invoke-abort-handler tok tag handler payload))
     ((not tok) (on-missing))
     (else (%invoke-shift-handler tok tag handler payload)))))

(def (perform! (tag : :symbol) payload)
  (%dispatch-effect tag payload (lambda () (error "Unhandled algebraic effect" tag))))

(def (try-perform! (tag : :symbol) payload (default-thunk : :procedure))
  (%dispatch-effect tag payload default-thunk))

;; Register effect-handler hooks into lower `runtime/concurrency` actor lane
;; so `runtime/concurrency` never imports upward into `runtime/continuation`.
(actor-continuation-lane-register-effect-handlers!
  with-effect-handlers
  (lambda (ht thunk pn) (with-effect-handlers/kind 'tail ht thunk pn #t))
  perform!
  resume-effect-k!
  make-tail-effect-handler
  effect-handler-installed?
  reset-effect-handler-metrics!
  current-continuation-epoch
  effect-handler-metrics)
