;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Adversarial Tests for ADR-0151 Pure-Scheme Fiber & SRFI-226
;;; Delimited Continuation Batch Runtime (`runtime/wavefront/continuation-batch.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/runtime/wavefront/continuation-batch)

(export continuation-batch-test)

(def (expect-raises thunk)
  (with-catch (lambda (_) #t)
              (lambda () (thunk) #f)))

(def continuation-batch-test
  (test-suite "ADR-0151 Scheme Fiber & SRFI-226 Continuation Batch Runtime"

    (test-case "3-in-1 json-proto policy + incremental POO inheritance"
      (check (.@ DefaultBatchContinuationPolicyJson uma-budget-mb) => 0)
      (check (.@ DefaultBatchContinuationPolicyJson resident-ngram-cap-mb) => 256)
      (check (.@ DefaultBatchContinuationPolicyJson disk-query-no-cache?) => #t)
      (check (.@ BatchContinuationScheduler. layers-per-cb) => 0)
      (check (.@ StratumSliceScheduler. layers-per-cb) => 8)
      (check (.@ EarlyExitContinuationScheduler. layers-per-cb) => 8)
      (check (.@ OverlapFiberScheduler. yield-on-pending?) => #t))

    (test-case "Declarative stratum partitioning (single-CB, 8L/CB, explicit L_exit)"
      (let* ((op-kind (lambda (i) (if (= (modulo i 2) 1) 7 1)))
             (s0 (compute-op-strata 16 op-kind 0 #f))
             (s1 (compute-op-strata 16 op-kind 4 #f))
             (s2 (compute-op-strata 16 op-kind 0 6)))
        (check s0 => '((0 . 16)))
        (check s1 => '((0 . 8) (8 . 16)))
        (check s2 => '((0 . 6) (6 . 16)))))

    (test-case "Async ticket polling yields fiber & overlaps sibling aux fiber"
      (let* ((st (make-wave-scheduler-state))
             (polls 0)
             (aux-ran? #f)
             (submitted '())
             (poll-fn (lambda (_tk)
                        (set! polls (+ polls 1))
                        (if (>= polls 20) 1 0)))
             (wait-fn (lambda (_tk) 0)))
        (let-values (((rc aux-val)
                      (.call OverlapFiberScheduler. .run-wave!
                        st 10 (lambda (_) 1)
                        (lambda () 0)
                        (lambda (lo hi b p lm _a)
                          (set! submitted (cons (list lo hi b p lm) submitted))
                          0)
                        poll-fn wait-fn (lambda () (void))
                        (lambda (_b _lm) 0)
                        4 16 1 0
                        (lambda () (set! aux-ran? #t) 'ngram-ok))))
          (check rc => 0)
          (check aux-val => 'ngram-ok)
          (check aux-ran? => #t)
          (check (length submitted) => 1)
          (let ((ws (wave-scheduler-stats st)))
            (check (continuation-wave-stats-waves-completed ws) => 1)
            (check (continuation-wave-stats-aux-overlaps ws) => 1)
            (check (> (continuation-wave-stats-actor-yields ws) 0) => #t)))))

    (test-case "SRFI-226 one-shot live tail capture & batched resume + double-resume rejected"
      (let* ((st (make-wave-scheduler-state))
             (log '())
             (op-kind (lambda (_) 1))
             (susp (.call BatchContinuationScheduler. .run-wave!
                     st 20 op-kind
                     (lambda () 0)
                     (lambda (lo hi b p lm _a)
                       (set! log (append log (list (list lo hi b p lm))))
                       0)
                     (lambda (_tk) 1)
                     (lambda (_tk) 0)
                     (lambda () (void))
                     (lambda (b lm) (set! log (append log (list (list 'end b lm)))) 0)
                     1 10 1 0
                     #f
                     (lambda (_sidx op-hi) (if (= op-hi 8) 'capture 'continue))
                     8 4 4 #t #t)))
        (check (pair? susp) => #t)
        (check (car susp) => 'captured-tail)
        (let ((h (cdr susp)))
          ;; Only prefix [0..8) ran at B=1 before suspension!
          (check log => '((0 8 1 10 0)))
          (check (can-resume-layer-continuation? h (wave-scheduler-epoch st) #t) => #t)
          ;; Resume captured one-shot tail with batched B=8!
          (let-values (((rc _aux)
                        (.call BatchContinuationScheduler. .resume-tail! st h (cons 8 10) #t)))
            (check rc => 0))
          (check log => '((0 8 1 10 0) (8 20 8 10 1) (end 8 1)))
          ;; Mutant 6: double-resume MUST be rejected!
          (check (can-resume-layer-continuation? h (wave-scheduler-epoch st) #t) => #f)
          (check (expect-raises
                   (lambda ()
                     (.call BatchContinuationScheduler. .resume-tail! st h (cons 8 10) #t)))
                 => #t)
          (let ((ws (wave-scheduler-stats st)))
            (check (continuation-wave-stats-cont-captures ws) => 1)
            (check (continuation-wave-stats-cont-resumes ws) => 1)))))

    (test-case "Adversarial guards: reduced-K lossless capture & incomplete 4-stream HC rejected"
      (let ((st (make-wave-scheduler-state)))
        ;; Mutant 3: inexact reduced-K prefix cannot be captured in lossless mode
        (check (expect-raises
                 (lambda ()
                   (.call BatchContinuationScheduler. .run-wave!
                     st 20 (lambda (_i) 1)
                     (lambda () 0) (lambda (_lo _hi _b _p _lm _a) 0)
                     (lambda (_tk) 1) (lambda (_tk) 0) (lambda () (void)) (lambda (_b _lm) 0)
                     1 0 1 0 #f (lambda (_si _hi) 'capture) 8 4 4 #f #t)))
               => #t)
        ;; Mutant 4: 1 stream captured instead of 4 Hyper-Connection streams rejected
        (check (expect-raises
                 (lambda ()
                   (.call BatchContinuationScheduler. .run-wave!
                     st 20 (lambda (_i) 1)
                     (lambda () 0) (lambda (_lo _hi _b _p _lm _a) 0)
                     (lambda (_tk) 1) (lambda (_tk) 0) (lambda () (void)) (lambda (_b _lm) 0)
                     1 0 1 0 #f (lambda (_si _hi) 'capture) 8 1 4 #t #t)))
               => #t)))

    (test-case "Clean abort-to-control-prompt stops tail CBs, releases tickets, advances epoch"
      (let* ((st (make-wave-scheduler-state))
             (ep0 (wave-scheduler-epoch st))
             (released 0)
             (submits 0)
             (res (.call BatchContinuationScheduler. .run-wave!
                    st 20 (lambda (_i) 1)
                    (lambda () 0)
                    (lambda (_lo _hi _b _p _lm _a) (set! submits (+ submits 1)) 0)
                    (lambda (_tk) 1) (lambda (_tk) 0)
                    (lambda () (set! released (+ released 1)))
                    (lambda (_b _lm) 0)
                    4 0 1 0 #f
                    (lambda (_sidx _hi) 'abort)
                    8 1 1 #t #t)))
        (check (car res) => 'wave-aborted)
        (check submits => 1) ; tail [8..20) NEVER submitted!
        (check released => 1)
        (check (wave-scheduler-epoch st) => (+ ep0 1))
        (check (continuation-wave-stats-waves-aborted (wave-scheduler-stats st)) => 1)))

    (test-case "Leviathan-Chen & SpecInfer exact unbiased stochastic verification (temp > 0)"
      ;; Scaled distribution S = 1000: p = #(500 300 200), q = #(250 500 250)
      (let ((p #(500 300 200))
            (q #(250 500 250)))
        (let-values (((acc? tok sa sr) (leviathan-chen-verify-step p q 0 0.5 0.1)))
          ;; p[0]=500 >= q[0]=250 -> accept with prob 1; sumAcc=250+300+200=750, sumRes=250
          (check acc? => #t)
          (check tok => 0)
          (check sa => 750)
          (check sr => 250)
          (check (+ sa sr) => 1000))
        (let-values (((acc? tok sa sr) (leviathan-chen-verify-step p q 1 0.9 0.5)))
          ;; p[1]=300 < q[1]=500, u=0.9 > 0.6 -> reject, sample residual (only tok 0 has res=250!)
          (check acc? => #f)
          (check tok => 0)
          (check (+ sa sr) => 1000))
        ;; SpecInfer sibling-branch deterministic draft (Suffix / N-gram)
        (let-values (((bidx tok _rem) (specinfer-tree-verify-step p '(2 0) '(0.9 0.1) 0.5)))
          ;; Branch 0 (tok 2, p=200/1000=0.2): u=0.9 rejects; rem sum=800, tok 0 has 500/800=0.625, u=0.1 accepts!
          (check bidx => 1)
          (check tok => 0))))

    (test-case "Adaptive host-probed UMA zero-page-fault memory admission guard (Lean Theorem 13)"
      (let* ((g4-ok (check-uma-zero-pagefault-budget
                      DefaultBatchContinuationPolicyJson 2048 512 256 128 #t))
             (live-bud (uma-budget-report-budget-mb g4-ok))
             (q4-mmap-bad (check-uma-zero-pagefault-budget
                            DefaultBatchContinuationPolicyJson (+ live-bud 2048) 0 0 256 #t))
             (q4-nocache-bad (check-uma-zero-pagefault-budget
                               DefaultBatchContinuationPolicyJson 2048 512 0 128 #f)))
        (check (>= live-bud 2048) => #t)
        (check (uma-budget-report-admitted? g4-ok) => #t)
        (check (uma-budget-report-admitted? q4-mmap-bad) => #f)
        (check (uma-budget-report-reason q4-mmap-bad) => 'uma-budget-exceeded)
        (check (uma-budget-report-admitted? q4-nocache-bad) => #f)
        (check (uma-budget-report-reason q4-nocache-bad) => 'disk-query-missing-f-nocache)))))
