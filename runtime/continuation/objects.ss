;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Clean object-layer facade for `Runtime.continuation`:
;;; Multi-prompt delimited continuation control objects, algebraic inference
;;; effects, and composable inference runners delegating low-level SRFI-226/230
;;; mechanics to `Runtime.fanout-primitives` and pure brackets to `funcs.ss`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/lease/emmu-slab-arena "./types.ss"
        (only-in :tao3k/kontinuum/std/contracts/compiler-exec-capability
                 make-compiler-continuation-capability
                 register-compiler-continuation-capability!)
        "./funcs.ss"
        :tao3k/kontinuum/runtime/concurrency/objects)
(export continuation-backend-symbol
        reset reset-thunk
        shift shift-proc
        make-inference-prompt-tag
        call-with-prompt-tag
        abort-to-prompt-tag
        shift-to-prompt-tag
        call-with-effect-barrier
        with-inference-mark
        current-inference-marks
        make-linear-oneshot
        invoke-linear-oneshot!
        promote-linear-oneshot!
        linear-oneshot-state
        linear-oneshot-consumed?
        (struct-out prompt-tag)
        (struct-out decode-effect)
        (struct-out fork-effect)
        (struct-out suspend-effect)
        (struct-out backtrack-effect)
        (struct-out rollback-checkpoint)
        (struct-out oneshot-guard)
        (struct-out mcts-search-report)
        (struct-out semantic-rollback-report)
        (struct-out nested-control-report)
        emit-token!
        fork-branches!
        suspend-for-tool!
        backtrack!
        run-effect-loop
        run-mcts-cow-search
        run-semantic-rollback-verification
        run-nested-prompt-composition
        continuation-objects-fault-count
        reset-continuation-objects-fault-count!)

(def *continuation-objects-fault-count* (make-atomic-fxbox 0))
(def (continuation-objects-fault-count) => :fixnum (atomic-fxbox-ref *continuation-objects-fault-count* (memory-order acquire)))
(def (reset-continuation-objects-fault-count!) (atomic-fxbox-set! *continuation-objects-fault-count* 0 (memory-order release)) (void))
(def (%continuation-objects-record-fault! _e) (atomic-fxbox-fetch-add! *continuation-objects-fault-count* 1 (memory-order relaxed)) (void))

;;; -------------------------------------------------------------------------
;;; 1. Multi-Prompt Delimited Continuations, Marks & Effect Barriers
;;; -------------------------------------------------------------------------

(def (continuation-backend-symbol)
  => :symbol
  (control-runtime-kind))

(def (make-inference-prompt-tag (name : :symbol))
  => prompt-tag
  (make-prompt-tag name (make-prompt-token name)))

(def %default-prompt-tag (make-inference-prompt-tag 'default))

(def (call-with-prompt-tag (tag : prompt-tag) (thunk : :procedure) (handler : :procedure))
  (call-with-control-prompt (prompt-tag-token tag) thunk handler))

(def (abort-to-prompt-tag (tag : prompt-tag) payload)
  (abort-to-control-prompt (prompt-tag-token tag) payload))

(def (shift-to-prompt-tag (tag : prompt-tag) (receiver : :procedure))
  (shift-to-control-prompt (prompt-tag-token tag) receiver))

(def (call-with-effect-barrier (thunk : :procedure))
  (call-with-control-barrier thunk))

(def (with-inference-mark (key : :symbol) val (thunk : :procedure))
  (with-control-mark key val thunk))

(def (current-inference-marks (key : :symbol))
  => :list
  (current-control-marks key))

(def (reset-thunk (thunk : :procedure))
  (call-with-prompt-tag %default-prompt-tag thunk values))

(def (shift-proc (receiver : :procedure))
  (shift-to-prompt-tag %default-prompt-tag receiver))

(defrules reset ()
  ((_ body ...) (reset-thunk (lambda () body ...))))

(defrules shift ()
  ((_ k body ...) (shift-proc (lambda (k) body ...))))

;;; -------------------------------------------------------------------------
;;; 2. Inference Algebraic Effects
;;; -------------------------------------------------------------------------

(def (emit-token! (candidates : :list))
  (shift k (make-decode-effect candidates k)))

(def (fork-branches! (branches : :list))
  (shift k (make-fork-effect branches k)))

(def (suspend-for-tool! (tool-name : :string) payload (eta-ms : :integer))
  (shift k (make-suspend-effect tool-name payload eta-ms k)))

(def (backtrack! reason)
  (shift _k (make-backtrack-effect reason)))

(def (run-effect-loop (thunk : :procedure) (handler : :procedure))
  (handler (reset (thunk))))

;;; -------------------------------------------------------------------------
;;; 3. Composable Inference Control Runners (Built on `funcs.ss` Brackets)
;;; -------------------------------------------------------------------------

(def (run-mcts-cow-search (depth : :fixnum) (fanout : :fixnum))
  => mcts-search-report
  (let* ((tag-search (make-inference-prompt-tag 'mcts-search))
         (branches (range-list fanout))
         (expanded 0) (pruned 0) (leaves 0) (peak-phys 0))
    (let-values (((_ zero-leak?)
                  (with-cow-arena (+ (* (expt fanout depth) 4) 32) 256 2
                    (lambda (arena root)
                      (with-inference-mark 'mcts-root depth
                        (lambda ()
                          (let explore ((seq root) (d 0))
                            (if (= d depth)
                              (begin (set! leaves (+ leaves 1)) '(leaf))
                              (call-with-prompt-tag
                               tag-search
                               (lambda ()
                                 (explore
                                  (shift-to-prompt-tag
                                   tag-search
                                   (lambda (k)
                                     (apply append
                                            (map (lambda (bid)
                                                   (if (and (= d 1) (= (modulo bid 2) 1))
                                                     (begin (set! pruned (+ pruned 1)) '())
                                                     (with-cow-fork seq 1
                                                       (lambda (child)
                                                         (set! expanded (+ expanded 1))
                                                         (set! peak-phys (max peak-phys (emmu-arena-live-blocks arena)))
                                                         (k child)))))
                                                 branches))))
                                  (+ d 1)))
                               values)))))))))
      (let ((logical-blocks (* leaves (+ 2 depth))))
        (make-mcts-search-report expanded pruned leaves logical-blocks peak-phys
                                 (percent-saved logical-blocks peak-phys) zero-leak?)))))

(def (run-semantic-rollback-verification (sessions : :fixnum))
  => semantic-rollback-report
  (let ((tag-ckpt (make-inference-prompt-tag 'semantic-ckpt))
        (rollbacks 0) (kont-toks 0) (cfg-toks 0))
    (let-values (((_ zero-leak?)
                  (with-cow-arena (+ (* sessions 4) 16) 256 1
                    (lambda (_arena root)
                      (fold-range sessions #t
                        (lambda (i _acc)
                          (let ((fails-first? (= (modulo i 3) 0)))
                            (with-cow-fork root 2
                              (lambda (base-seq)
                                (set! kont-toks (+ kont-toks 16))
                                (set! cfg-toks (+ cfg-toks 16))
                                (call-with-prompt-tag
                                 tag-ckpt
                                 (lambda ()
                                   (let ((attempt
                                          (shift-to-prompt-tag
                                           tag-ckpt
                                           (lambda (k)
                                             (let ((r1 (with-cow-fork base-seq 1
                                                         (lambda (_s1)
                                                           (set! kont-toks (+ kont-toks 8))
                                                           (set! cfg-toks (+ cfg-toks 8))
                                                           (k (cons 1 fails-first?))))))
                                               (if (eq? r1 'semantic-violation)
                                                 (begin
                                                   (set! rollbacks (+ rollbacks 1))
                                                   (with-cow-fork base-seq 1
                                                     (lambda (_s2)
                                                       (set! kont-toks (+ kont-toks 8))
                                                       (set! cfg-toks (+ cfg-toks 24))
                                                       (k (cons 2 #f)))))
                                                 r1))))))
                                     (if (cdr attempt) 'semantic-violation 'ok)))
                                 values))))))))))
      (make-semantic-rollback-report sessions rollbacks kont-toks cfg-toks
                                     (percent-saved cfg-toks kont-toks) zero-leak?))))

(def (run-nested-prompt-composition (episodes : :fixnum))
  => nested-control-report
  (let ((tag-budget (make-inference-prompt-tag 'budget-fence))
        (tag-tool (make-inference-prompt-tag 'tool-suspend))
        (completed 0) (aborts 0) (tool-suspends 0)
        (marks-ok? #t) (linear-blocked? #f))
    (let ((guard (make-linear-oneshot (lambda (x) (+ x 1)))))
      (invoke-linear-oneshot! guard 41)
      (with-catch
        (lambda (_e) (%continuation-objects-record-fault! _e) (set! linear-blocked? (linear-oneshot-consumed? guard)))
        (lambda () (invoke-linear-oneshot! guard 42))))
    (let-values (((_ zero-leak?)
                  (with-cow-arena (+ (* episodes 6) 32) 256 1
                    (lambda (_arena root)
                      (fold-range episodes #t
                        (lambda (i _acc)
                          (with-cow-fork root 1
                            (lambda (_seq)
                              (call-with-prompt-tag
                               tag-budget
                               (lambda ()
                                 (with-inference-mark 'episode i
                                   (lambda ()
                                     (call-with-prompt-tag
                                      tag-tool
                                      (lambda ()
                                        (with-inference-mark 'stage 'tool-call
                                          (lambda ()
                                            (let ((ms (current-inference-marks 'episode)))
                                              (unless (and (pair? ms) (= (car ms) i))
                                                (set! marks-ok? #f)))
                                            (let ((ans (shift-to-prompt-tag
                                                        tag-tool
                                                        (lambda (k)
                                                          (set! tool-suspends (+ tool-suspends 1))
                                                          (k (+ i 100))))))
                                              (when (= (modulo i 4) 0)
                                                (abort-to-prompt-tag tag-budget 'budget-exceeded))
                                              (set! completed (+ completed 1))
                                              ans))))
                                      values))))
                               (lambda (reason)
                                 (when (eq? reason 'budget-exceeded)
                                   (set! aborts (+ aborts 1)))
                                 reason))))))))))
      (make-nested-control-report episodes completed aborts tool-suspends
                                  marks-ok? linear-blocked? zero-leak?))))

;; Register compiler continuation slice into Tier-1 registry (Theorem 63).
(register-compiler-continuation-capability!
  (make-compiler-continuation-capability
    'runtime-continuation-objects
    reset-thunk
    backtrack!
    backtrack-effect?))
