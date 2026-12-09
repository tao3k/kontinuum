;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Delimited control prompts, composable & native atomic one-shot continuations,
;;; continuation marks, continuation barriers, and unbypassable commit barriers
;;; backed directly by Gerbil `:std/control` (`runtime/concurrency/control.ss`).
;;;
;;; Formal grounding: `ContinuationFrameSafety.lean` (C5 Thms 1-4) &
;;; `EscapeVelocityComposition.lean` (C5 x C8 Thm 4).

(export control-runtime-kind
        with-cleanup
        with-cleanup-fast
        make-prompt-token
        call-with-control-prompt
        abort-to-control-prompt
        shift-to-control-prompt
        shift-one-shot-to-control-prompt
        call-with-control-barrier
        with-control-mark
        with-control-mark-frame
        current-control-marks
        current-control-marks-until
        (struct-out commit-barrier-error)
        with-commit-barrier-sentinel
        with-commit-barrier
        current-commit-barrier-depth
        find-crossed-commit-barrier)

(def %non-tail-guard (list 'kont-non-tail-guard))
(def %commit-barrier-mark-key 'kontinuum/control/commit-barrier)
(def %commit-barrier-depth (make-parameter 0))

;; Structured error raised whenever `shift`, `abort`, or `clone` attempts to
;; cross an enclosing commit barrier (flushed SSE or committed external write).
(defstruct commit-barrier-error
  ((reason       : :symbol)
   (operation    : :symbol)
   target)
  final: #t
  id: tao3k/kontinuum#commit-barrier-error)

;; Suspension-transparent cleanup bracket: runs `cleanup` on normal return or
;; exception/abort unwind, NEVER on delimited continuation `shift` suspension.
;; Uses `with-exception-handler` (NOT `with-catch`) so there is zero captured
;; undelimited `call/cc` to time-travel across resumed / multi-shot continuations.
(def (with-cleanup (cleanup : :procedure) (thunk : :procedure))
  (let ((prev (current-exception-handler)))
    (let ((res (with-exception-handler
                 (lambda (e)
                   (with-exception-handler prev (lambda () (cleanup)))
                   (prev e))
                 thunk)))
      (cleanup)
      res)))

(cond-expand
 (,(with-catch (lambda (_) #f) (lambda () (import-module ':std/control) #t))
  (import (prefix-in :std/control ctrl.))

  (def (control-runtime-kind)
    => :symbol
    'native-control)

  (def (make-prompt-token (name : :symbol))
    (cons 'control-prompt (ctrl.make-continuation-prompt-tag name)))

  (def (call-with-control-prompt token (thunk : :procedure) (handler : :procedure))
    (let ((tag (cdr token)))
      (ctrl.call-with-continuation-prompt
        thunk
        tag
        (lambda (mode arg)
          (if (eq? mode 'raw-shift)
            (handler (arg handler))
            (handler arg))))))

  (def (abort-to-control-prompt token payload)
    (ctrl.abort-current-continuation (cdr token) 'abort payload))

  (def (shift-to-control-prompt token (receiver : :procedure))
    (let ((tag (cdr token)))
      (ctrl.call-with-composable-continuation
        (lambda (raw-k)
          (ctrl.abort-current-continuation
            tag
            'raw-shift
            (lambda (outer-handler)
              (let ((delimited-k
                     (lambda (v)
                       (call-with-control-prompt
                         token
                         (lambda () (raw-k v))
                         outer-handler))))
                (receiver delimited-k)))))
        tag)))

  ;; Native atomic one-shot composable capture:
  ;; invokes `(receiver delimited-k promote-fn)` where `raw-k` automatically
  ;; clears captured marks/stops/prefix boxes on single-shot consumption, and
  ;; `(promote-fn)` atomically upgrades `raw-k` to COW multi-shot on demand.
  (def (shift-one-shot-to-control-prompt token (receiver : :procedure))
    (let ((tag (cdr token)))
      (ctrl.call-with-one-shot-composable-continuation
        (lambda (raw-k)
          (ctrl.abort-current-continuation
            tag
            'raw-shift
            (lambda (outer-handler)
              (let ((delimited-k
                     (lambda (v)
                       (call-with-control-prompt
                         token
                         (lambda () (raw-k v))
                         outer-handler)))
                    (promote-fn
                     (lambda ()
                       (ctrl.promote-one-shot-continuation! raw-k))))
                (receiver delimited-k promote-fn)))))
        tag)))

  (def (call-with-control-barrier (thunk : :procedure))
    (ctrl.call-with-continuation-barrier thunk))

  (def (with-control-mark (key : :symbol) val (thunk : :procedure))
    (ctrl.call-with-continuation-mark key val thunk))

  (def (current-control-marks (key : :symbol))
    => :list
    (ctrl.continuation-mark-set->list (ctrl.current-continuation-marks) key)))

 (else
  (def (control-runtime-kind)
    => :symbol
    'portable-control)

  (def %p-prompt-stack (make-parameter '()))
  (def %p-mark-stack (make-parameter '()))
  (def %p-barrier-depth (make-parameter 0))

  (def (make-prompt-token (name : :symbol))
    (list 'prompt-token name))

  (def (%split-token-stack stack token)
    (let lp ((xs stack) (prefix '()))
      (cond
       ((null? xs) (values #f #f #f))
       ((eq? (vector-ref (car xs) 0) token) (values (reverse prefix) (car xs) (cdr xs)))
       (else (lp (cdr xs) (cons (car xs) prefix))))))

  (def (call-with-control-prompt token (thunk : :procedure) (handler : :procedure))
    (let ((saved-stack (%p-prompt-stack))
          (saved-marks (%p-mark-stack))
          (saved-barrier (%p-barrier-depth)))
      (call/cc
        (lambda (exit-k)
          (%p-prompt-stack (cons (vector token exit-k handler saved-marks saved-barrier) saved-stack))
          (let ((res (thunk)))
            (let* ((stack (%p-prompt-stack))
                   (top (car stack)))
              (%p-prompt-stack (cdr stack))
              (%p-mark-stack (vector-ref top 3))
              ((vector-ref top 1) res)))))))

  (def (abort-to-control-prompt token payload)
    (let-values (((_prefix frame rest) (%split-token-stack (%p-prompt-stack) token)))
      (unless frame (error "No active continuation prompt for token" token))
      (%p-prompt-stack rest)
      (%p-mark-stack (vector-ref frame 3))
      ((vector-ref frame 1) ((vector-ref frame 2) payload))))

  (def (shift-to-control-prompt token (receiver : :procedure))
    (let-values (((prefix frame rest) (%split-token-stack (%p-prompt-stack) token)))
      (unless frame (error "No active continuation prompt for token" token))
      (when (fx> (%p-barrier-depth) (vector-ref frame 4))
        (error "Cannot capture delimited continuation across continuation barrier" token))
      (let ((captured-marks (%p-mark-stack))
            (exit-k (vector-ref frame 1))
            (handler (vector-ref frame 2))
            (saved-marks (vector-ref frame 3)))
        (call/cc
          (lambda (raw-k)
            (let ((delimited-k
                   (lambda (v)
                     (call-with-control-prompt
                       token
                       (lambda ()
                         (%p-prompt-stack (append prefix (%p-prompt-stack)))
                         (%p-mark-stack captured-marks)
                         (raw-k v))
                       handler))))
              (%p-prompt-stack rest)
              (%p-mark-stack saved-marks)
              (exit-k (handler (receiver delimited-k)))))))))

  (def (shift-one-shot-to-control-prompt token (receiver : :procedure))
    (shift-to-control-prompt
      token
      (lambda (delimited-k)
        (receiver delimited-k (lambda () #t)))))

  (def (call-with-control-barrier (thunk : :procedure))
    (parameterize ((%p-barrier-depth (fx+ (%p-barrier-depth) 1)))
      (thunk)))

  (def (with-control-mark (key : :symbol) val (thunk : :procedure))
    (parameterize ((%p-mark-stack (cons (cons key val) (%p-mark-stack))))
      (thunk)))

  (def (current-control-marks (key : :symbol))
    => :list
    (foldr (lambda (entry acc) (if (eq? (car entry) key) (cons (cdr entry) acc) acc))
           '()
           (%p-mark-stack)))))

;; Guaranteed non-tail continuation mark frame so nested marks under the same
;; `key` are NEVER coalesced/overwritten by tail-call mark replacement.
(def (with-control-mark-frame (key : :symbol) val (thunk : :procedure))
  (with-control-mark key val
    (lambda ()
      (let ((res (thunk)))
        (if (eq? res %non-tail-guard) #f res)))))

;; Slice continuation marks for `key` innermost-first strictly up to `sentinel`
;; (`eq?`), excluding any outer enclosing frames beyond the delimited prompt.
(def (current-control-marks-until (key : :symbol) sentinel)
  => :list
  (let lp ((xs (current-control-marks key)) (acc '()))
    (cond
     ((null? xs) (reverse acc))
     ((eq? (car xs) sentinel) (reverse acc))
     (else (lp (cdr xs) (cons (car xs) acc))))))

;; Mark a prompt boundary for O(1)-fast-path exact commit-barrier slicing.
(def (with-commit-barrier-sentinel sentinel (thunk : :procedure))
  (with-control-mark-frame %commit-barrier-mark-key sentinel thunk))

(def (current-commit-barrier-depth)
  => :fixnum
  (:- (%commit-barrier-depth) :fixnum))

;; Unbypassable commit barrier (`C5` Thm 4): blocks BOTH raw `:std/control`
;; `shift`/`call-with-composable-continuation` AND exception-based
;; `abort-effect-handler` escapes targeting any prompt outside this frame.
;; Zero-`dynamic-wind`, suspension-transparent exact-once cleanup macro:
;; executes `cleanup-expr` exact-once on normal return or exception unwind
;; (never on delimited `shift` suspension) without wind-frame allocation.
(defrules with-cleanup-fast ()
  ((_ cleanup-expr body ...)
   (let ((__prev  (current-exception-handler))
         (__done? #f))
     (let ((__res (with-exception-handler
                    (lambda (__e)
                      (unless __done?
                        (set! __done? #t)
                        (with-exception-handler __prev (lambda () cleanup-expr)))
                      (__prev __e))
                    (lambda () body ...))))
       (unless __done?
         (set! __done? #t)
         cleanup-expr)
       __res))))

(def %cb-mark-sse-wire-flush   (cons 'commit-barrier 'sse-wire-flush))
(def %cb-mark-vm-linear-effect (cons 'commit-barrier 'vm-linear-effect))
(def %cb-mark-vm-buffered-tool (cons 'commit-barrier 'vm-buffered-tool))

(def (%commit-barrier-mark-for (reason : :symbol))
  (case reason
    ((sse-wire-flush)   %cb-mark-sse-wire-flush)
    ((vm-linear-effect) %cb-mark-vm-linear-effect)
    ((vm-buffered-tool) %cb-mark-vm-buffered-tool)
    (else (cons 'commit-barrier reason))))

(def (with-commit-barrier (reason : :symbol) (thunk : :procedure))
  (let ((mark (%commit-barrier-mark-for reason)))
    (parameterize ((%commit-barrier-depth (fx+ (current-commit-barrier-depth) 1)))
      (call-with-control-barrier
        (lambda ()
          (with-control-mark
            %commit-barrier-mark-key
            mark
            (lambda ()
              (let ((res (thunk)))
                (if (eq? res %non-tail-guard) #f res)))))))))

;; Returns the innermost crossed commit-barrier reason symbol if ANY
;; `with-commit-barrier` frame sits strictly between the current call site and
;; prompt `sentinel`; otherwise `#f`. O(1) when no barrier is active on thread.
(def (find-crossed-commit-barrier sentinel)
  (if (fx<= (current-commit-barrier-depth) 0)
    #f
    (let lp ((xs (current-control-marks %commit-barrier-mark-key)))
      (cond
       ((null? xs) #f)
       ((eq? (car xs) sentinel) #f)
       ((and (pair? (car xs)) (eq? (caar xs) 'commit-barrier))
        (cdar xs))
       (else (lp (cdr xs)))))))
