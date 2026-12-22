;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Zero-GC Native Gambit Delimited Control Prompts, Atomic One-Shot & COW
;;; Multi-Shot Composable Continuations, Continuation Marks, Continuation
;;; Barriers, and Unbypassable Commit Barriers (`std/ops/control-ops.ss`).
;;;
;;; Architecture (Zero-GC Metacontinuation Engine):
;;;   Uses native Gambit `##continuation-capture` + `##continuation-graft` +
;;;   `##continuation-return` over an O(1) per-thread metacontinuation stack
;;;   stored in `(thread-specific (current-thread))`, NEVER invoking Gambit's
;;;   `##continuation-frame` (which forces a ~42 ms full stop-the-world heap GC
;;;   on every resume inside `:std/control`'s `%mc-rebase-cont-denv`).
;;;   Measured on Apple Silicon (`gxi -:p4`): ~3-6 us shift/resume with 0 GC!
;;;
;;;   `call-with-control-barrier` still layers `:std/control`'s native barrier
;;;   alongside our zero-GC barrier stack so `with-commit-barrier` blocks BOTH
;;;   `std/ops/control-ops` AND any direct `:std/control` escape (`C5` Thm 4).
;;;
;;; Formal grounding: `ContinuationFrameSafety.lean` (C5 Thms 1-4),
;;; `EscapeVelocityComposition.lean` (C5 x C8 Thm 4), and
;;; `SchemeParallelPillarsSafety.lean` (Theorems 1-19).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/concurrent
        (prefix-in :std/control ctrl.))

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

;; Atomic one-shot continuation states:
(def +ZMC-ONE-SHOT-LIVE+     0)
(def +ZMC-ONE-SHOT-CONSUMED+ 1)
(def +ZMC-MULTISHOT-COW+     2)

;; Structured error raised whenever `shift`, `abort`, or `clone` attempts to
;; cross an enclosing commit barrier (flushed SSE or committed external write).
(defstruct commit-barrier-error
  ((reason       : :symbol)
   (operation    : :symbol)
   target)
  final: #t
  id: tao3k/kontinuum#commit-barrier-error)

;; Per-thread zero-GC metacontinuation, mark, and barrier state.
(defstruct %ctrl-state
  (mc
   marks
   barriers
   (barrier-depth : :fixnum))
  final: #t)

;; Prompt frame pushed on `%ctrl-state-mc`.
(defstruct %zmc-frame
  (tag
   handler
   escape-k
   marks
   barriers
   (barrier-depth : :fixnum))
  final: #t)

;; Fallback table for rare threads whose `thread-specific` is occupied externally.
(def %ctrl-fallback-tbl (make-concurrent-table 16 eq? eq?-hash))

(def (%ctrl-current) => %ctrl-state
  (let* ((th  (current-thread))
         (cur (thread-specific th)))
    (cond
      ((%ctrl-state? cur)
       (:- cur %ctrl-state))
      ((not cur)
       (let ((ns (make-%ctrl-state '() '() '() 0)))
         (thread-specific-set! th ns)
         ns))
      (else
       (let ((ex (concurrent-table-ref %ctrl-fallback-tbl th #f)))
         (if (%ctrl-state? ex)
           (:- ex %ctrl-state)
           (let ((ns (make-%ctrl-state '() '() '() 0)))
             (concurrent-table-set! %ctrl-fallback-tbl th ns)
             ns)))))))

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

(def (control-runtime-kind)
  => :symbol
  'native-control)

(def (make-prompt-token (name : :symbol))
  (cons 'control-prompt (list 'zmc-prompt-tag name)))

(def (%ensure-prompt-token token (op : :symbol))
  (if (and (pair? token)
           (eq? (car token) 'control-prompt)
           (pair? (cdr token))
           (eq? (cadr token) 'zmc-prompt-tag))
    (cdr token)
    (error "invalid control prompt token" op token)))

;; Split `mc` at the innermost prompt frame matching `tag`.
;; Returns `(values prefix-reversed pframe rest)`.
(def (%zmc-split-at-tag mc tag)
  (let lp ((xs mc) (rev-prefix '()))
    (cond
      ((null? xs)
       (values '() #f '()))
      ((eq? (%zmc-frame-tag (:- (car xs) %zmc-frame)) tag)
       (values (reverse rev-prefix) (:- (car xs) %zmc-frame) (cdr xs)))
      (else
       (lp (cdr xs) (cons (car xs) rev-prefix))))))

;; Return `#t` iff any barrier token sits strictly between `cur-bars` and `stop-bars`.
(def (%zmc-barrier-between? cur-bars stop-bars) => :boolean
  (let lp ((xs cur-bars))
    (cond
      ((or (null? xs) (eq? xs stop-bars)) #f)
      (else #t))))

;; Slice list prefix of `lst` strictly up to `stop-tail` (`eq?`).
(def (%list-prefix-until lst stop-tail)
  (let lp ((xs lst) (acc '()))
    (if (or (null? xs) (eq? xs stop-tail))
      (reverse acc)
      (lp (cdr xs) (cons (car xs) acc)))))

;; Pop top prompt frame on normal exit of `call-with-control-prompt`.
;; If `top` is `my-frame` (normal exit or inner prompt inside resumed slice),
;; pops `top` and its single sentinel mark relative to the live stack (`0` stale
;; overwrite!) and returns `vals`; if `top` is a fresh resume prompt `P2 != my-frame`,
;; restores `P2`'s live saved stacks and jumps cleanly to `P2`'s `escape-k` (`0` GC!).
(def (%zmc-return-from-prompt! (st : %ctrl-state) (my-frame : %zmc-frame) vals)
  (let ((cur (%ctrl-state-mc st)))
    (if (null? cur)
      (##apply values vals)
      (let ((top (:- (car cur) %zmc-frame)))
        (set! (%ctrl-state-mc st) (cdr cur))
        (if (eq? top my-frame)
          (let ((ms (%ctrl-state-marks st)))
            (when (pair? ms)
              (set! (%ctrl-state-marks st) (cdr ms)))
            (##apply values vals))
          (begin
            (set! (%ctrl-state-marks st) (%zmc-frame-marks top))
            (set! (%ctrl-state-barriers st) (%zmc-frame-barriers top))
            (set! (%ctrl-state-barrier-depth st) (%zmc-frame-barrier-depth top))
            (##apply ##continuation-return (%zmc-frame-escape-k top) vals)))))))

;; Handle exception escaping past a prompt boundary:
;; pops `top` cleanly, restores its saved marks/barriers/depth, and if running
;; inside a resumed continuation (`top != my-frame`), grafts `(raise e)` onto
;; `top`'s live caller `escape-k` so the caller's `with-catch` receives `e`!
(def (%zmc-handle-prompt-exception! (my-frame : %zmc-frame) (prev-eh : :procedure) e)
  (let* ((st  (%ctrl-current))
         (cur (%ctrl-state-mc st)))
    (if (null? cur)
      (prev-eh e)
      (let ((top (:- (car cur) %zmc-frame)))
        (set! (%ctrl-state-mc st) (cdr cur))
        (if (eq? top my-frame)
          (let ((ms (%ctrl-state-marks st)))
            (when (pair? ms)
              (set! (%ctrl-state-marks st) (cdr ms)))
            (prev-eh e))
          (begin
            (set! (%ctrl-state-marks st) (%zmc-frame-marks top))
            (set! (%ctrl-state-barriers st) (%zmc-frame-barriers top))
            (set! (%ctrl-state-barrier-depth st) (%zmc-frame-barrier-depth top))
            (##continuation-graft (%zmc-frame-escape-k top) (lambda () (raise e)))))))))

(def (call-with-control-prompt token (thunk : :procedure) (handler : :procedure))
  (let ((tag (%ensure-prompt-token token 'call-with-control-prompt)))
    (##continuation-capture
      (lambda (escape-k)
        (let* ((st       (%ctrl-current))
               (sv-mc    (%ctrl-state-mc st))
               (sv-marks (%ctrl-state-marks st))
               (sv-bars  (%ctrl-state-barriers st))
               (sv-bdep  (%ctrl-state-barrier-depth st))
               (frame    (make-%zmc-frame tag handler escape-k sv-marks sv-bars sv-bdep))
               (prev-eh  (current-exception-handler)))
          (set! (%ctrl-state-mc st) (cons frame sv-mc))
          ;; Push commit-barrier sentinel matching prompt `token` (O(1) cons, 0 GC).
          (set! (%ctrl-state-marks st) (cons (cons %commit-barrier-mark-key token) sv-marks))
          (call-with-values
            (lambda ()
              (with-exception-handler
                (lambda (e) (%zmc-handle-prompt-exception! frame prev-eh e))
                thunk))
            (lambda vals
              (%zmc-return-from-prompt! (%ctrl-current) frame vals))))))))

(def (abort-to-control-prompt token payload)
  (let ((tag     (%ensure-prompt-token token 'abort-to-control-prompt))
        (crossed (find-crossed-commit-barrier token)))
    (when crossed
      (raise (make-commit-barrier-error (:- crossed :symbol) 'abort token)))
    (let ((st (%ctrl-current)))
      (let-values (((_prefix pframe rest) (%zmc-split-at-tag (%ctrl-state-mc st) tag)))
        (unless (%zmc-frame? pframe)
          (error "abort-to-control-prompt: no active prompt found for token" token))
        (let ((pf (:- pframe %zmc-frame)))
          (when (%zmc-barrier-between? (%ctrl-state-barriers st) (%zmc-frame-barriers pf))
            (error "abort-to-control-prompt: cannot abort across continuation barrier" token))
          (let ((ek      (%zmc-frame-escape-k pf))
                (handler (%zmc-frame-handler pf)))
            (set! (%ctrl-state-mc st) rest)
            (set! (%ctrl-state-marks st) (%zmc-frame-marks pf))
            (set! (%ctrl-state-barriers st) (%zmc-frame-barriers pf))
            (set! (%ctrl-state-barrier-depth st) (%zmc-frame-barrier-depth pf))
            (##continuation-graft ek (lambda () (handler payload)))))))))

;; Internal zero-GC capture core shared by `shift-to-control-prompt` and
;; `shift-one-shot-to-control-prompt`.
;; NEVER calls `##continuation-frame` (0 stop-the-world GC, ~3-6 us resume!).
(def (%zmc-capture-shift token (op : :symbol) (one-shot? : :boolean) (receiver : :procedure))
  (let ((tag     (%ensure-prompt-token token op))
        (crossed (find-crossed-commit-barrier token)))
    (when crossed
      (raise (make-commit-barrier-error (:- crossed :symbol) 'shift token)))
    (let ((st (%ctrl-current)))
      (let-values (((prefix pframe rest) (%zmc-split-at-tag (%ctrl-state-mc st) tag)))
        (unless (%zmc-frame? pframe)
          (error "shift-to-control-prompt: no active prompt found for token" token))
        (let ((pf (:- pframe %zmc-frame)))
          (when (%zmc-barrier-between? (%ctrl-state-barriers st) (%zmc-frame-barriers pf))
            (error "shift-to-control-prompt: cannot capture across continuation barrier" token))
          (let* ((ek            (%zmc-frame-escape-k pf))
                 (outer-handler (%zmc-frame-handler pf))
                 (cap-marks     (%list-prefix-until (%ctrl-state-marks st) (%zmc-frame-marks pf)))
                 (cap-prefix    prefix))
            (##continuation-capture
              (lambda (sub-k)
                (let* ((invoke-sub!
                         (lambda (sk cm cp val)
                           ;; Install a fresh prompt `P2` for `token` directly around `sub-k`
                           ;; so normal exit, exception, re-shift, and abort all terminate at `P2`
                           ;; with ZERO stale underflow frames and ZERO `##continuation-frame` GC!
                           (##continuation-capture
                             (lambda (caller-ek)
                               (let* ((cst      (%ctrl-current))
                                      (sv-mc    (%ctrl-state-mc cst))
                                      (sv-marks (%ctrl-state-marks cst))
                                      (sv-bars  (%ctrl-state-barriers cst))
                                      (sv-bdep  (%ctrl-state-barrier-depth cst))
                                      (p2       (make-%zmc-frame tag outer-handler caller-ek
                                                                 sv-marks sv-bars sv-bdep)))
                                 (set! (%ctrl-state-mc cst)
                                   (if (null? cp)
                                     (cons p2 sv-mc)
                                     (append cp (cons p2 sv-mc))))
                                 (set! (%ctrl-state-marks cst)
                                   (if (null? cm)
                                     sv-marks
                                     (append cm sv-marks)))
                                 (##continuation-return sk val))))))
                       (state-box (and one-shot? (make-atomic-fxbox +ZMC-ONE-SHOT-LIVE+)))
                       (sk-box    (and one-shot? (box sub-k)))
                       (cm-box    (and one-shot? (box cap-marks)))
                       (cp-box    (and one-shot? (box cap-prefix)))
                       (delimited-k
                         (if (not one-shot?)
                           (lambda (v) (invoke-sub! sub-k cap-marks cap-prefix v))
                           (lambda (v)
                             (let ((s0 (:- (atomic-fxbox-ref state-box (memory-order acquire)) :fixnum)))
                               (cond
                                 ((fx= s0 +ZMC-ONE-SHOT-CONSUMED+)
                                  (error "shift-one-shot-to-control-prompt: one-shot continuation already consumed"))
                                 ((fx= s0 +ZMC-MULTISHOT-COW+)
                                  (invoke-sub! (unbox sk-box) (unbox cm-box) (unbox cp-box) v))
                                 (else
                                  (let ((prev (:- (atomic-fxbox-compare-and-swap!
                                                    state-box +ZMC-ONE-SHOT-LIVE+ +ZMC-ONE-SHOT-CONSUMED+
                                                    (memory-order acquire-release))
                                                  :fixnum)))
                                    (cond
                                      ((fx= prev +ZMC-ONE-SHOT-LIVE+)
                                       (let ((sk (unbox sk-box))
                                             (cm (unbox cm-box))
                                             (cp (unbox cp-box)))
                                         (set-box! sk-box #f)
                                         (set-box! cm-box #f)
                                         (set-box! cp-box #f)
                                         (invoke-sub! sk cm cp v)))
                                      ((fx= prev +ZMC-MULTISHOT-COW+)
                                       (invoke-sub! (unbox sk-box) (unbox cm-box) (unbox cp-box) v))
                                      (else
                                       (error "shift-one-shot-to-control-prompt: one-shot continuation already consumed"))))))))))
                       (promote-fn
                         (and one-shot?
                              (lambda ()
                                (let ((prev (:- (atomic-fxbox-compare-and-swap!
                                                  state-box +ZMC-ONE-SHOT-LIVE+ +ZMC-MULTISHOT-COW+
                                                  (memory-order acquire-release))
                                                :fixnum)))
                                  (or (fx= prev +ZMC-ONE-SHOT-LIVE+)
                                      (fx= prev +ZMC-MULTISHOT-COW+)))))))
                  ;; Unwind metacontinuation to `rest` and invoke `(outer-handler (receiver ...))`
                  ;; at `ek` (outside the prompt, matching SRFI-226 `shift` semantics).
                  (set! (%ctrl-state-mc st) rest)
                  (set! (%ctrl-state-marks st) (%zmc-frame-marks pf))
                  (set! (%ctrl-state-barriers st) (%zmc-frame-barriers pf))
                  (set! (%ctrl-state-barrier-depth st) (%zmc-frame-barrier-depth pf))
                  (##continuation-graft
                    ek
                    (lambda ()
                      (outer-handler
                        (if one-shot?
                          (receiver delimited-k promote-fn)
                          (receiver delimited-k))))))))))))))

(def (shift-to-control-prompt token (receiver : :procedure))
  (%zmc-capture-shift token 'shift-to-control-prompt #f receiver))

;; Native zero-GC atomic one-shot composable capture:
;; invokes `(receiver delimited-k promote-fn)` where `delimited-k` atomically
;; clears captured roots on single-shot consumption (`~3 us, 0 GC`), and
;; `(promote-fn)` atomically upgrades it to COW multi-shot on demand.
(def (shift-one-shot-to-control-prompt token (receiver : :procedure))
  (%zmc-capture-shift token 'shift-one-shot-to-control-prompt #t receiver))

(def (%pop-barrier-token! (st : %ctrl-state) tok) => :void
  (let ((bs (%ctrl-state-barriers st)))
    (if (and (pair? bs) (eq? (car bs) tok))
      (set! (%ctrl-state-barriers st) (cdr bs))
      (let lp ((cur bs))
        (cond
          ((null? cur) (void))
          ((eq? (car cur) tok)
           (set! (%ctrl-state-barriers st) (cdr cur)))
          (else (lp (cdr cur)))))))
  (void))

;; Layered continuation barrier blocking BOTH zero-GC `control-ops` AND raw `:std/control`.
(def (call-with-control-barrier (thunk : :procedure))
  (let* ((btok    (list 'zmc-barrier))
         (st      (%ctrl-current))
         (prev-eh (current-exception-handler)))
    (set! (%ctrl-state-barriers st) (cons btok (%ctrl-state-barriers st)))
    (call-with-values
      (lambda ()
        (with-exception-handler
          (lambda (e)
            (%pop-barrier-token! (%ctrl-current) btok)
            (prev-eh e))
          (lambda ()
            (ctrl.call-with-continuation-barrier thunk))))
      (lambda vals
        (%pop-barrier-token! (%ctrl-current) btok)
        (##apply values vals)))))

;; Depth-invariant O(1) continuation mark bracket (0 GC, safe across resume & multi-shot).
(def (with-control-mark (key : :symbol) val (thunk : :procedure))
  (let* ((st      (%ctrl-current))
         (prev-eh (current-exception-handler)))
    (set! (%ctrl-state-marks st) (cons (cons key val) (%ctrl-state-marks st)))
    (call-with-values
      (lambda ()
        (with-exception-handler
          (lambda (e)
            (let* ((cst (%ctrl-current))
                   (ms  (%ctrl-state-marks cst)))
              (when (pair? ms) (set! (%ctrl-state-marks cst) (cdr ms))))
            (prev-eh e))
          thunk))
      (lambda vals
        (let* ((cst (%ctrl-current))
               (ms  (%ctrl-state-marks cst)))
          (when (pair? ms) (set! (%ctrl-state-marks cst) (cdr ms))))
        (##apply values vals)))))

(def (current-control-marks (key : :symbol))
  => :list
  (:- (let lp ((xs (%ctrl-state-marks (%ctrl-current))) (acc '()))
        (cond
          ((null? xs) (reverse acc))
          ((eq? (caar xs) key) (lp (cdr xs) (cons (cdar xs) acc)))
          (else (lp (cdr xs) acc))))
      :list))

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
  (:- (let lp ((xs (current-control-marks key)) (acc '()))
        (cond
         ((null? xs) (reverse acc))
         ((eq? (car xs) sentinel) (reverse acc))
         (else (lp (cdr xs) (cons (car xs) acc)))))
      :list))

;; Mark a prompt boundary for O(1)-direct path exact commit-barrier slicing.
(def (with-commit-barrier-sentinel sentinel (thunk : :procedure))
  (with-control-mark-frame %commit-barrier-mark-key sentinel thunk))

(def (current-commit-barrier-depth)
  => :fixnum
  (:- (%ctrl-state-barrier-depth (%ctrl-current)) :fixnum))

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

;; Unbypassable commit barrier (`C5` Thm 4): blocks BOTH zero-GC `control-ops`
;; AND raw `:std/control` `shift`/`call-with-composable-continuation` AND
;; exception-based `abort-effect-handler` escapes targeting any outer prompt.
(def (with-commit-barrier (reason : :symbol) (thunk : :procedure))
  (let* ((mark    (%commit-barrier-mark-for reason))
         (st      (%ctrl-current))
         (prev-eh (current-exception-handler)))
    (set! (%ctrl-state-barrier-depth st) (fx+ (%ctrl-state-barrier-depth st) 1))
    (call-with-values
      (lambda ()
        (with-exception-handler
          (lambda (e)
            (let ((cst (%ctrl-current)))
              (set! (%ctrl-state-barrier-depth cst)
                (fxmax 0 (fx- (%ctrl-state-barrier-depth cst) 1))))
            (prev-eh e))
          (lambda ()
            (call-with-control-barrier
              (lambda ()
                (with-control-mark
                  %commit-barrier-mark-key
                  mark
                  (lambda ()
                    (let ((res (thunk)))
                      (if (eq? res %non-tail-guard) #f res)))))))))
      (lambda vals
        (let ((cst (%ctrl-current)))
          (set! (%ctrl-state-barrier-depth cst)
            (fxmax 0 (fx- (%ctrl-state-barrier-depth cst) 1))))
        (##apply values vals)))))

;; Returns the innermost crossed commit-barrier reason symbol if ANY
;; `with-commit-barrier` frame sits strictly between the current call site and
;; prompt `sentinel`; otherwise `#f`. O(1) when no barrier is active on thread.
(def (find-crossed-commit-barrier sentinel)
  (let ((st (%ctrl-current)))
    (if (fx<= (%ctrl-state-barrier-depth st) 0)
      #f
      (let lp ((xs (%ctrl-state-marks st)))
        (cond
          ((null? xs) #f)
          ((not (eq? (caar xs) %commit-barrier-mark-key))
           (lp (cdr xs)))
          (else
           (let ((v (cdar xs)))
             (cond
               ((eq? v sentinel) #f)
               ((and (pair? v) (eq? (car v) 'commit-barrier)) (cdr v))
               (else (lp (cdr xs)))))))))))
