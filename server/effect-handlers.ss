;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Certified SRFI-226 Delimited-Continuation Algebraic Effect Handler Core
;;; (`server/effect-handlers.ss`, ADR-0066 + ADR-0073 §3.6 C5 Hardened).
;;;
;;; Implements all 4 formally verified prompt specialization modes
;;; (`Srfi226CompilerFrameSafety.lean` Thms 1-6):
;;;   0. `tail-effect-handler`  — zero-capture direct call (allowed inside commit barrier)
;;;   1. `abort-effect-handler` — zero-capture token-scoped unwind (commit-barrier guarded)
;;;   2. `one-shot` `effect-continuation` — native `:std/control` one-shot capture,
;;;      0 `clone-fn` overhead, immediate GC root clearing on resume/abort
;;;   3. `multi-shot` COW (`clone-effect-k!` / `fork-effect-k!`) — linearizable
;;;      4-state CAS (`PENDING -> CLONING -> PENDING`), native COW promotion,
;;;      and exact per-handle affine `clone/drop` refcount conservation
;;;
;;; Every suspended `effect-continuation` snapshots its delimited-segment
;;; `frame-demand-descriptor` (`read-set`, `opaque-top?`, `barrier-floor`,
;;; `code-digest`, `schema-epoch`) and owned `continuation-resource` list
;;; directly from SRFI-226 continuation marks (inspectable without resuming `k`).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/runtime/concurrency/continuation-core)

(export +EFFECT-K-PENDING+
        +EFFECT-K-RESUMED+
        +EFFECT-K-ABORTED+
        +EFFECT-K-CLONING+
        (struct-out effect-continuation)
        (struct-out tail-effect-handler)
        (struct-out abort-effect-handler)
        effect-continuation-state
        effect-continuation-mode
        resume-effect-k!
        abort-effect-k!
        clone-effect-k!
        try-clone-effect-k!
        fork-effect-k!
        make-effect-handler-table
        extend-effect-handler-table
        effect-handler-installed?
        with-effect-handlers
        perform!
        try-perform!
        reset-effect-handler-metrics!
        effect-handler-metrics
        ;; Re-export certified commit-barrier, affine-resource & demand-descriptor core:
        (struct-out commit-barrier-error)
        with-commit-barrier
        current-commit-barrier-depth
        (struct-out continuation-resource)
        (struct-out continuation-clone-error)
        (struct-out frame-demand-descriptor)
        with-continuation-resource
        resources-cloneable?
        with-demand-reads
        with-opaque-foreign-effect
        with-frame-watermarks
        with-frame-code-stamp
        unified-barrier-floor
        rewind-cut-admitted?
        frame-demand-frontier-closed?
        frame-demand-in-cone?
        frame-demand->ascent-rows
        frame-migration-admitted?)

;; Lock-free 4-state linearizable continuation guard:
;;   0 = pending, 1 = resumed, 2 = aborted, 3 = cloning (transient exclusive lock).
(def +EFFECT-K-PENDING+ 0)
(def +EFFECT-K-RESUMED+ 1)
(def +EFFECT-K-ABORTED+ 2)
(def +EFFECT-K-CLONING+ 3)

(def +MODE-ONE-SHOT+   0)
(def +MODE-MULTI-SHOT+ 1)

;; Dynamic stack of active effect handler frames: each entry is `#(prompt-token handler-table)`.
(def %active-effect-stack (make-parameter '()))

;; Lock-free telemetry counters.
(def %effect-prompts-installed      (make-fx-counter 0))
(def %effect-dispatches             (make-fx-counter 0))
(def %effect-resumes                (make-fx-counter 0))
(def %effect-aborts                 (make-fx-counter 0))
(def %effect-double-rejected        (make-fx-counter 0))
(def %effect-multishot-clones       (make-fx-counter 0))
(def %effect-barrier-rejections     (make-fx-counter 0))
(def %effect-resource-clones        (make-fx-counter 0))
(def %effect-resource-drops         (make-fx-counter 0))
(def %effect-opaque-captures        (make-fx-counter 0))
(def %effect-uncloneable-rejections (make-fx-counter 0))

(def (reset-effect-handler-metrics!) => :void
  (fx-counter-set! %effect-prompts-installed 0)
  (fx-counter-set! %effect-dispatches 0)
  (fx-counter-set! %effect-resumes 0)
  (fx-counter-set! %effect-aborts 0)
  (fx-counter-set! %effect-double-rejected 0)
  (fx-counter-set! %effect-multishot-clones 0)
  (fx-counter-set! %effect-barrier-rejections 0)
  (fx-counter-set! %effect-resource-clones 0)
  (fx-counter-set! %effect-resource-drops 0)
  (fx-counter-set! %effect-opaque-captures 0)
  (fx-counter-set! %effect-uncloneable-rejections 0)
  (void))

(def (effect-handler-metrics)
  (hash ("prompts_installed"      (fx-counter-ref %effect-prompts-installed))
        ("effect_dispatches"      (fx-counter-ref %effect-dispatches))
        ("effect_resumes"         (fx-counter-ref %effect-resumes))
        ("effect_aborts"          (fx-counter-ref %effect-aborts))
        ("double_resume_rejected" (fx-counter-ref %effect-double-rejected))
        ("multishot_clones"       (fx-counter-ref %effect-multishot-clones))
        ("barrier_rejections"     (fx-counter-ref %effect-barrier-rejections))
        ("resource_clones"        (fx-counter-ref %effect-resource-clones))
        ("resource_drops"         (fx-counter-ref %effect-resource-drops))
        ("opaque_captures"        (fx-counter-ref %effect-opaque-captures))
        ("uncloneable_rejections" (fx-counter-ref %effect-uncloneable-rejections))))

(defstruct effect-continuation
  (guard
   cont-box
   promote-box
   mode-box
   (resources : :list)
   (demand    : frame-demand-descriptor))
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

(defstruct %abort-effect-escape
  (token
   payload
   (handler : abort-effect-handler))
  final: #t)

(defstruct %rethrow-effect-escape
  (exn)
  final: #t)

(def (effect-continuation-state (ek : effect-continuation)) => :fixnum
  (using (k ek :- effect-continuation)
    (fx-counter-ref k.guard)))

(def (effect-continuation-mode (ek : effect-continuation)) => :symbol
  (using (k ek :- effect-continuation)
    (if (fx= (fx-counter-ref k.mode-box) +MODE-MULTI-SHOT+)
      'multi-shot
      'one-shot)))

;; Claim `PENDING -> target-state`, spinning briefly only while another thread
;; finishes a nanosecond `CLONING` transition so concurrent clone + resume/abort
;; stays strictly linearizable.
(def (%claim-pending! guard (target : :fixnum)) => :fixnum
  (let lp ()
    => :fixnum
    (let ((prev (fx-counter-cas! guard +EFFECT-K-PENDING+ target)))
      (if (fx= prev +EFFECT-K-CLONING+)
        (begin (thread-yield!) (lp))
        prev))))

;;; Atomically claim `ek` (`PENDING -> RESUMED`), clear GC boxes, and resume
;;; with `val`. Zero `clone-fn` overhead (`C5` Thm 3 one-shot ownership move).
;;; Fail-closed: returns `'already-settled` if already resumed or aborted.
(def (resume-effect-k! (ek : effect-continuation) val)
  (using (k ek :- effect-continuation)
    (let ((prev (%claim-pending! k.guard +EFFECT-K-RESUMED+)))
      (if (fx= prev +EFFECT-K-PENDING+)
        (let ((proc (:- (unbox k.cont-box) :procedure)))
          (set-box! k.cont-box #f)
          (set-box! k.promote-box #f)
          (fx-counter-add! %effect-resumes 1)
          (proc val))
        (begin
          (fx-counter-add! %effect-double-rejected 1)
          'already-settled)))))

;;; Atomically abort a pending continuation (`PENDING -> ABORTED`), clear GC
;;; boxes, and drop every owned affine resource in LIFO order EXACTLY ONCE.
(def (abort-effect-k! (ek : effect-continuation)) => :boolean
  (using (k ek :- effect-continuation)
    (let ((prev (%claim-pending! k.guard +EFFECT-K-ABORTED+)))
      (if (fx= prev +EFFECT-K-PENDING+)
        (begin
          (set-box! k.cont-box #f)
          (set-box! k.promote-box #f)
          (fx-counter-add! %effect-aborts 1)
          (when (pair? k.resources)
            (let ((nd (drop-continuation-resources! k.resources)))
              (fx-counter-add! %effect-resource-drops nd)))
          #t)
        #f))))

;;; Linearizable COW `multi-shot` clone (`C5` Thms 2-3):
;;;   - Promotes the underlying native `:std/control` continuation to COW.
;;;   - Invokes `clone-fn` on every owned affine resource (`+1` refcnt each),
;;;     failing closed if any handle lacks `clone-fn` (raises `continuation-clone-error`).
;;;   - Returns a fresh independent `effect-continuation` (`PENDING`), or
;;;     `'already-settled` if `ek` was already resumed or aborted.
(def (clone-effect-k! (ek : effect-continuation))
  (using (k ek :- effect-continuation)
    (let ((prev (%claim-pending! k.guard +EFFECT-K-CLONING+)))
      (if (not (fx= prev +EFFECT-K-PENDING+))
        (begin
          (fx-counter-add! %effect-double-rejected 1)
          'already-settled)
        (with-catch
          (lambda (e)
            (fx-counter-set! k.guard +EFFECT-K-PENDING+)
            (when (continuation-clone-error? e)
              (fx-counter-add! %effect-uncloneable-rejections 1))
            (raise e))
          (lambda ()
            (unless (resources-cloneable? k.resources)
              ;; Delegate to `clone-continuation-resources!` for exact resource id.
              (clone-continuation-resources! k.resources))
            (let ((promote (unbox k.promote-box))
                  (proc    (:- (unbox k.cont-box) :procedure)))
              (when (procedure? promote)
                (promote)
                (fx-counter-set! k.mode-box +MODE-MULTI-SHOT+))
              (when (pair? k.resources)
                (let ((nc (clone-continuation-resources! k.resources)))
                  (fx-counter-add! %effect-resource-clones nc)))
              (let ((dup (make-effect-continuation
                           (make-fx-counter +EFFECT-K-PENDING+)
                           (box proc)
                           (box #f) ;; already promoted to COW multi-shot
                           (make-fx-counter +MODE-MULTI-SHOT+)
                           k.resources
                           k.demand)))
                (fx-counter-add! %effect-multishot-clones 1)
                (fx-counter-set! k.guard +EFFECT-K-PENDING+)
                dup))))))))

;;; Non-throwing variant of `clone-effect-k!`: returns fresh `effect-continuation`,
;;; `'already-settled`, or `'uncloneable-resource`.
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
              (error "Cannot fork already-settled effect continuation" d)
              '()))))))))

(def (%valid-handler-entry x)
  (if (or (tail-effect-handler? x) (abort-effect-handler? x) (procedure? x))
    x
    (error "effect handler entry must be procedure, tail-effect-handler, or abort-effect-handler" x)))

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
         ((tail-effect-handler? v) (void))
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
        (if (or (tail-effect-handler? fn) (abort-effect-handler? fn) (procedure? fn))
          (values tok fn (cdr frames))
          (lp (cdr frames)))))))

(def (%assert-no-commit-barrier-crossed! tok (op : :symbol) (tag : :symbol)) => :void
  (let ((reason (find-crossed-commit-barrier tok)))
    (when reason
      (fx-counter-add! %effect-barrier-rejections 1)
      (raise (make-commit-barrier-error (:- reason :symbol) op tag))))
  (void))

(def (%invoke-tail-handler (th : tail-effect-handler) payload outer-frames)
  (fx-counter-add! %effect-dispatches 1)
  (let ((res (parameterize ((%active-effect-stack outer-frames))
               ((tail-effect-handler-fn th) payload))))
    (fx-counter-add! %effect-resumes 1)
    res))

(def (%invoke-abort-handler tok (tag : :symbol) (ah : abort-effect-handler) payload)
  (%assert-no-commit-barrier-crossed! tok 'abort tag)
  (fx-counter-add! %effect-dispatches 1)
  (raise (make-%abort-effect-escape tok payload ah)))

(def (%invoke-shift-handler tok (tag : :symbol) handler payload)
  (%assert-no-commit-barrier-crossed! tok 'shift tag)
  (let* ((resources (capture-continuation-resources tok))
         (demand    (capture-frame-demand-descriptor tok resources)))
    (when (frame-demand-descriptor-opaque-top? demand)
      (fx-counter-add! %effect-opaque-captures 1))
    (shift-one-shot-to-control-prompt
      tok
      (lambda (k promote-fn)
        (vector tag payload k handler promote-fn resources demand)))))

(def (effect-handler-installed? (tag : :symbol)) => :boolean
  (let-values (((_tok fn _outer) (%lookup-effect-frame tag)))
    (and fn #t)))

;;; Install a deep algebraic effect handler boundary backed by SRFI-226
;;; `call-with-control-prompt` (with commit-barrier, affine-resource & demand
;;; sentinels), or zero-capture `parameterize` / token-scoped escape for `tail`/`abort`.
(def (with-effect-handlers (handler-table :~ hash-table?)
                           (thunk : :procedure)
                           (prompt-name : :symbol := 'kont-effect-prompt))
  (fx-counter-add! %effect-prompts-installed 1)
  (let ((kind (%table-dispatch-kind handler-table)))
    (cond
     ((eq? kind 'tail)
      (parameterize ((%active-effect-stack
                       (cons (vector #f handler-table) (%active-effect-stack))))
        (thunk)))
     ((eq? kind 'fast-abort)
      (let ((abort-tok (cons 'abort-prompt prompt-name)))
        (with-catch
          (lambda (ex)
            (if (and (%abort-effect-escape? ex)
                     (eq? (%abort-effect-escape-token ex) abort-tok))
              (begin
                (fx-counter-add! %effect-aborts 1)
                ((abort-effect-handler-fn (%abort-effect-escape-handler ex))
                 (%abort-effect-escape-payload ex)))
              (raise ex)))
          (lambda ()
            (with-commit-barrier-sentinel
              abort-tok
              (lambda ()
                (parameterize ((%active-effect-stack
                                 (cons (vector abort-tok handler-table) (%active-effect-stack))))
                  (thunk))))))))
     (else
      (let ((token (make-prompt-token prompt-name)))
        ;; Never wrap `call-with-control-prompt` in an outer `with-catch`:
        ;; `with-catch` captures an undelimited `call/cc` that time-travels
        ;; back to the original call site when a resumed continuation aborts!
        ;; Instead route exceptions via `with-exception-handler` +
        ;; `abort-to-control-prompt` to the CURRENT live prompt instantiation.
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
              (fx-counter-add! %effect-aborts 1)
              ((abort-effect-handler-fn (%abort-effect-escape-handler msg))
               (%abort-effect-escape-payload msg)))
             ((%rethrow-effect-escape? msg)
              (raise (%rethrow-effect-escape-exn msg)))
             (else
              (let ((payload    (vector-ref msg 1))
                    (k          (:- (vector-ref msg 2) :procedure))
                    (handler    (:- (vector-ref msg 3) :procedure))
                    (promote-fn (vector-ref msg 4))
                    (resources  (:- (vector-ref msg 5) :list))
                    (demand     (:- (vector-ref msg 6) frame-demand-descriptor)))
                (fx-counter-add! %effect-dispatches 1)
                (handler payload
                         (make-effect-continuation
                           (make-fx-counter +EFFECT-K-PENDING+)
                           (box k)
                           (box promote-fn)
                           (make-fx-counter +MODE-ONE-SHOT+)
                           resources
                           demand))))))))))))

(def (perform! (tag : :symbol) payload)
  (let-values (((tok handler outer) (%lookup-effect-frame tag)))
    (cond
     ((tail-effect-handler? handler)
      (%invoke-tail-handler handler payload outer))
     ((abort-effect-handler? handler)
      (%invoke-abort-handler tok tag handler payload))
     ((not tok)
      (error "Unhandled algebraic effect" tag))
     (else
      (%invoke-shift-handler tok tag handler payload)))))

(def (try-perform! (tag : :symbol) payload (default-thunk : :procedure))
  (let-values (((tok handler outer) (%lookup-effect-frame tag)))
    (cond
     ((tail-effect-handler? handler)
      (%invoke-tail-handler handler payload outer))
     ((abort-effect-handler? handler)
      (%invoke-abort-handler tok tag handler payload))
     ((not tok)
      (default-thunk))
     (else
      (%invoke-shift-handler tok tag handler payload)))))
