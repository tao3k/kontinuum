;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/runtime/continuation/objects)
(export continuation-test)

(def continuation-test
  (test-suite "Runtime.continuation"
    (test-case "delimited continuation reset/shift multi-shot capture"
      (let* ((mod (.get Runtime continuation))
             (eff (reset (let ((x (fork-branches! '(10 20 30)))) (+ x 5))))
             (k (fork-effect-k eff))
             (vals (map k (fork-effect-branches eff))))
        (check (procedure? (.get mod reset-thunk)) => #t)
        (check vals => '(15 25 35))))

    (test-case "multi-prompt tags, continuation marks, and linear one-shot replay rejection"
      (let* ((mod (.get Runtime continuation))
             (make-tag (.get mod make-inference-prompt-tag))
             (with-tag (.get mod call-with-prompt-tag))
             (abort-tag (.get mod abort-to-prompt-tag))
             (with-mark (.get mod with-inference-mark))
             (get-marks (.get mod current-inference-marks))
             (make-1shot (.get mod make-linear-oneshot))
             (call-1shot! (.get mod invoke-linear-oneshot!))
             (consumed? (.get mod linear-oneshot-consumed?))
             (outer (make-tag 'budget))
             (inner (make-tag 'tool))
             (seen-marks #f)
             (res
              (with-tag outer
                (lambda ()
                  (with-mark 'scope 'outer
                    (lambda ()
                      (with-tag inner
                        (lambda ()
                          (with-mark 'scope 'inner
                            (lambda ()
                              (set! seen-marks (get-marks 'scope))
                              (abort-tag outer 'budget-hit))))
                        (lambda (v) v)))))
                (lambda (reason) (list 'aborted reason))))
             (guard (make-1shot (lambda (x) (* x 2))))
             (first-val (call-1shot! guard 21))
             (second-rejected? #f))
        (check res => '(aborted budget-hit))
        (check seen-marks => '(inner outer))
        (check first-val => 42)
        (check (consumed? guard) => #t)
        (with-catch
          (lambda (_e) (set! second-rejected? #t))
          (lambda () (call-1shot! guard 22)))
        (check second-rejected? => #t)))

    (test-case "delimited multi-shot MCTS COW search with mid-tree verifier pruning"
      (let* ((mod (.get Runtime continuation))
             (rep ((.get mod run-mcts-cow-search) 3 4)))
        (check (mcts-search-report? rep) => #t)
        ;; Depth 0: 4 children; Depth 1: 4*2=8 kept, 4*2=8 pruned; Depth 2: 8*4=32 leaves
        (check (mcts-search-report-pruned-branches rep) => 8)
        (check (mcts-search-report-surviving-leaves rep) => 32)
        (check (> (mcts-search-report-kv-saved-pct rep) 80) => #t)
        (check (mcts-search-report-zero-leak? rep) => #t)))

    (test-case "mid-stream semantic contract rollback saves suffix retry compute with zero leak"
      (let* ((mod (.get Runtime continuation))
             (rep ((.get mod run-semantic-rollback-verification) 24)))
        (check (semantic-rollback-report? rep) => #t)
        (check (semantic-rollback-report-rollback-count rep) => 8)
        (check (< (semantic-rollback-report-kont-tokens-computed rep)
                  (semantic-rollback-report-cfg-retry-tokens-computed rep)) => #t)
        (check (>= (semantic-rollback-report-tokens-saved-pct rep) 15) => #t)
        (check (semantic-rollback-report-zero-leak? rep) => #t)))

    (test-case "nested 3-tag prompt composition with marks, budget aborts, and linear fence"
      (let* ((mod (.get Runtime continuation))
             (rep ((.get mod run-nested-prompt-composition) 32)))
        (check (nested-control-report? rep) => #t)
        (check (nested-control-report-episodes rep) => 32)
        (check (nested-control-report-budget-aborts rep) => 8)
        (check (nested-control-report-completed-branches rep) => 24)
        (check (nested-control-report-tool-suspensions rep) => 32)
        (check (nested-control-report-marks-verified? rep) => #t)
        (check (nested-control-report-linear-replay-blocked? rep) => #t)
        (check (nested-control-report-zero-leak? rep) => #t)))

    (test-case "SRFI-226 dynamic environment (parameterize) and dynamic-wind guard discipline across multi-shot fork and abort"
      (let* ((mod (.get Runtime continuation))
             (make-tag (.get mod make-inference-prompt-tag))
             (with-tag (.get mod call-with-prompt-tag))
             (abort-tag (.get mod abort-to-prompt-tag))
             (shift-tag (.get mod shift-to-prompt-tag))
             (branch-param (make-parameter 'root))
             (tag-branch (make-tag 'branch-env))
             (observed-params
              (with-tag tag-branch
                (lambda ()
                  (parameterize ((branch-param 'prefix))
                    (let ((tag-choice
                           (shift-tag tag-branch
                             (lambda (k)
                               ;; Capture under 'prefix, then invoke k under two isolated parameter scopes
                               (list (parameterize ((branch-param 'caller-a)) (k 'A))
                                     (parameterize ((branch-param 'caller-b)) (k 'B)))))))
                      ;; Inside the resumed delimited continuation, captured 'prefix must hold
                      (cons tag-choice (branch-param)))))
                values))
             ;; Verify outer parameterize is restored intact after prompt exits
             (outer-after (branch-param))
             ;; Verify dynamic-wind before/after thunks run cleanly across multi-shot shift and abort
             (wind-log '())
             (tag-wind (make-tag 'wind-scope))
             (wind-res
              (with-tag tag-wind
                (lambda ()
                  (dynamic-wind
                    (lambda () (set! wind-log (cons 'enter wind-log)))
                    (lambda ()
                      (let ((v (shift-tag tag-wind
                                 (lambda (k)
                                   (list (k 1) (k 2))))))
                        (* v 10)))
                    (lambda () (set! wind-log (cons 'leave wind-log)))))
                values))
             (abort-log '())
             (tag-abort (make-tag 'wind-abort))
             (abort-res
              (with-tag tag-abort
                (lambda ()
                  (dynamic-wind
                    (lambda () (set! abort-log (cons 'enter abort-log)))
                    (lambda () (abort-tag tag-abort 'early-stop))
                    (lambda () (set! abort-log (cons 'leave abort-log)))))
                (lambda (r) (list 'stopped r)))))
        ;; Multi-shot resumption restores captured dynamic parameter ('prefix) on both branches
        (check observed-params => '((A . prefix) (B . prefix)))
        (check outer-after => 'root)
        ;; dynamic-wind entered initially, left on shift, re-entered/left for k(1) and k(2)
        (check wind-res => '(10 20))
        (check (reverse wind-log) => '(enter leave enter leave enter leave))
        ;; Abort across dynamic-wind runs the exact leave cleanup thunk once
        (check abort-res => '(stopped early-stop))
        (check (reverse abort-log) => '(enter leave))))))
