;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure SRFI-226 Delimited-Continuation Algebraic Effect Handler Substrate
;;; (`server/effect-handlers.ss`, ADR-0066).
;;;
;;; Replaces hardcoded imperative `if/else` and `(cond ((eq? reason ...) ...))`
;;; trampoline loops across Kontinuum's server control plane with first-class,
;;; composable, O(1) table-dispatched deep algebraic effect handlers built
;;; directly on `call-with-control-prompt` / `shift-to-control-prompt`:
;;;   - `with-effect-handlers`: installs a prompt + O(1) symbol->handler table.
;;;   - `perform!`: captures the one-shot CAS-guarded delimited continuation up
;;;     to the nearest enclosing handler for `tag` and invokes `(handler payload ek)`.
;;;   - `resume-effect-k!` / `abort-effect-k!`: atomic one-shot CAS (`0 -> 1|2`)
;;;     preventing double-resumption or post-abort resurrection.
;;;   - Nested handlers automatically delegate unhandled effects upward to outer
;;;     scopes, and handlers execute in the outer dynamic scope (zero self-recursion).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/control)

(export +EFFECT-K-PENDING+
        +EFFECT-K-RESUMED+
        +EFFECT-K-ABORTED+
        (struct-out effect-continuation)
        (struct-out tail-effect-handler)
        (struct-out abort-effect-handler)
        effect-continuation-state
        resume-effect-k!
        abort-effect-k!
        make-effect-handler-table
        extend-effect-handler-table
        effect-handler-installed?
        with-effect-handlers
        perform!
        try-perform!
        reset-effect-handler-metrics!
        effect-handler-metrics)

;; Lock-free 3-state one-shot guard: 0=pending, 1=resumed, 2=aborted.
(def +EFFECT-K-PENDING+ 0)
(def +EFFECT-K-RESUMED+ 1)
(def +EFFECT-K-ABORTED+ 2)

;; Dynamic stack of active effect handler frames: each entry is `#(prompt-token handler-table)`.
(def %active-effect-stack (make-parameter '()))

;; Lock-free telemetry counters.
(def %effect-prompts-installed (make-fx-counter 0))
(def %effect-dispatches        (make-fx-counter 0))
(def %effect-resumes           (make-fx-counter 0))
(def %effect-aborts            (make-fx-counter 0))
(def %effect-double-rejected   (make-fx-counter 0))

(def (reset-effect-handler-metrics!) => :void
  (fx-counter-set! %effect-prompts-installed 0)
  (fx-counter-set! %effect-dispatches 0)
  (fx-counter-set! %effect-resumes 0)
  (fx-counter-set! %effect-aborts 0)
  (fx-counter-set! %effect-double-rejected 0)
  (void))

(def (effect-handler-metrics)
  (hash ("prompts_installed"      (fx-counter-ref %effect-prompts-installed))
        ("effect_dispatches"      (fx-counter-ref %effect-dispatches))
        ("effect_resumes"         (fx-counter-ref %effect-resumes))
        ("effect_aborts"          (fx-counter-ref %effect-aborts))
        ("double_resume_rejected" (fx-counter-ref %effect-double-rejected))))

(defstruct effect-continuation
  (guard
   (cont  : :procedure))
  final: #t
  id: tao3k/kontinuum#effect-continuation)

;; Koka-style zero-capture tail-resumptive handler wrapper: `(fn payload) -> value`.
;; Executes directly in the outer dynamic effect stack without invoking
;; `##continuation-capture` (avoids multi-millisecond SMP stop-the-world stack
;; heapification on hot per-wave inference effects).
(defstruct tail-effect-handler
  ((fn : :procedure))
  final: #t
  id: tao3k/kontinuum#tail-effect-handler)

;; Stage XXI-4 (Lean Thm 6): Zero-capture abort-only handler wrapper `(fn payload) -> value`.
;; Unwinds directly to its exact matching prompt token via private exception sentinel
;; (zero `##continuation-capture` SMP stack heapification, exact outer dynamic scope).
(defstruct abort-effect-handler
  ((fn : :procedure))
  final: #t
  id: tao3k/kontinuum#abort-effect-handler)

(defstruct %abort-effect-escape
  (token
   payload
   (handler : abort-effect-handler))
  final: #t)

(def (effect-continuation-state (ek : effect-continuation)) => :fixnum
  (using (k ek :- effect-continuation)
    (fx-counter-ref k.guard)))

;;; Atomically claim the one-shot guard (`0 -> 1`) and resume `ek` with `val`.
;;; Fail-closed: returns `'already-settled` if `ek` was already resumed or aborted.
(def (resume-effect-k! (ek : effect-continuation) val)
  (using (k ek :- effect-continuation)
    (let ((prev (fx-counter-cas! k.guard +EFFECT-K-PENDING+ +EFFECT-K-RESUMED+)))
      (if (fx= prev +EFFECT-K-PENDING+)
        (begin
          (fx-counter-add! %effect-resumes 1)
          (k.cont val))
        (begin
          (fx-counter-add! %effect-double-rejected 1)
          'already-settled)))))

;;; Atomically abort a pending one-shot continuation (`0 -> 2`), preventing late resume.
(def (abort-effect-k! (ek : effect-continuation)) => :boolean
  (using (k ek :- effect-continuation)
    (let ((prev (fx-counter-cas! k.guard +EFFECT-K-PENDING+ +EFFECT-K-ABORTED+)))
      (if (fx= prev +EFFECT-K-PENDING+)
        (begin
          (fx-counter-add! %effect-aborts 1)
          #t)
        #f))))

(def (%valid-handler-entry x)
  (if (or (tail-effect-handler? x) (abort-effect-handler? x) (procedure? x))
    x
    (error "effect handler entry must be procedure, tail-effect-handler, or abort-effect-handler" x)))

;;; Build an O(1) `eq?` handler dispatch table from `(tag . handler-fn)` pairs.
;;; Each entry is `(lambda (payload ek) ...)` (full delimited continuation),
;;; `(make-tail-effect-handler (lambda (payload) ...))` (zero-capture tail fast path),
;;; or `(make-abort-effect-handler (lambda (payload) ...))` (zero-capture abort fast path).
(def (make-effect-handler-table . bindings)
  (let ((ht (make-hash-table-eq)))
    (for-each
      (lambda (b)
        (hash-put! ht (:- (car b) :symbol) (%valid-handler-entry (cdr b))))
      bindings)
    ht))

;;; Pure functional extension of an existing handler table (does not mutate `base`).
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

(def (%invoke-tail-handler (th : tail-effect-handler) payload outer-frames)
  (fx-counter-add! %effect-dispatches 1)
  (let ((res (parameterize ((%active-effect-stack outer-frames))
               ((tail-effect-handler-fn th) payload))))
    (fx-counter-add! %effect-resumes 1)
    res))

(def (%invoke-abort-handler tok (ah : abort-effect-handler) payload)
  (fx-counter-add! %effect-dispatches 1)
  (raise (make-%abort-effect-escape tok payload ah)))

(def (effect-handler-installed? (tag : :symbol)) => :boolean
  (let-values (((_tok fn _outer) (%lookup-effect-frame tag)))
    (and fn #t)))

;;; Install a deep algebraic effect handler boundary backed by SRFI-226
;;; `call-with-control-prompt`, or zero-capture `parameterize` / token-scoped
;;; escape when all handlers in `handler-table` are tail/abort entries.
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
            (parameterize ((%active-effect-stack
                             (cons (vector abort-tok handler-table) (%active-effect-stack))))
              (thunk))))))
     (else
      (let ((token (make-prompt-token prompt-name)))
        (with-catch
          (lambda (ex)
            (if (and (%abort-effect-escape? ex)
                     (eq? (%abort-effect-escape-token ex) token))
              (begin
                (fx-counter-add! %effect-aborts 1)
                ((abort-effect-handler-fn (%abort-effect-escape-handler ex))
                 (%abort-effect-escape-payload ex)))
              (raise ex)))
          (lambda ()
            (call-with-control-prompt
              token
              (lambda ()
                (parameterize ((%active-effect-stack
                                 (cons (vector token handler-table) (%active-effect-stack))))
                  (thunk)))
              (lambda (eff-vec)
                (let ((payload (vector-ref eff-vec 1))
                      (k       (:- (vector-ref eff-vec 2) :procedure))
                      (handler (:- (vector-ref eff-vec 3) :procedure)))
                  (fx-counter-add! %effect-dispatches 1)
                  (handler payload
                           (make-effect-continuation
                             (make-fx-counter +EFFECT-K-PENDING+)
                             k))))))))))))

;;; Perform an algebraic effect `tag` with `payload`. Dispatches in O(1) directly
;;; to the nearest enclosing handler registered for `tag`. Fail-closed on unhandled effect.
(def (perform! (tag : :symbol) payload)
  (let-values (((tok handler outer) (%lookup-effect-frame tag)))
    (cond
     ((tail-effect-handler? handler)
      (%invoke-tail-handler handler payload outer))
     ((abort-effect-handler? handler)
      (%invoke-abort-handler tok handler payload))
     ((not tok)
      (error "Unhandled algebraic effect" tag))
     (else
      (shift-to-control-prompt
        tok
        (lambda (k)
          (vector tag payload k handler)))))))

;;; Perform `tag` if an enclosing handler is installed; otherwise execute `(default-thunk)`
;;; directly with zero continuation capture overhead.
(def (try-perform! (tag : :symbol) payload (default-thunk : :procedure))
  (let-values (((tok handler outer) (%lookup-effect-frame tag)))
    (cond
     ((tail-effect-handler? handler)
      (%invoke-tail-handler handler payload outer))
     ((abort-effect-handler? handler)
      (%invoke-abort-handler tok handler payload))
     ((not tok)
      (default-thunk))
     (else
      (shift-to-control-prompt
        tok
        (lambda (k)
          (vector tag payload k handler)))))))
