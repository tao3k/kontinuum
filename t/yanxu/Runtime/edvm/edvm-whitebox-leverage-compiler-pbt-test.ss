;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Tests for White-Box Open-Weight Multiplicative Leverage Compiler:
;;;   - Sealed `EdvmScopeType` export verification
;;;   - Norm-preserving white-box orthogonal dead-basin repulsion (annihilation at alpha=1,
;;;     reversal at alpha>1, norm invariance, fail-closed rejection on alpha=0 / unnormalized / extra tokens)
;;;   - Router-subspace collinearity measurement & UMA-bounded intent task-circuit compilation
;;;   - Compound 105-mnat thinking gate (exact-answer fence, mandatory DFA-bound L0, ceiling guard)
;;;   - Single-wave batch multiplier & orthogonal micro-adapter Gram-Schmidt non-interference
;;;   - `:clan/poo` DynamicConfig synthesis & selective `LeanPoo` recertification framing

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler)

(export edvm-whitebox-leverage-compiler-pbt-test)

(def edvm-whitebox-leverage-compiler-pbt-test
  (test-suite "Runtime.Edvm White-Box Open-Weight Multiplicative Leverage Compiler PBT"
    (test-case "EdvmScopeType sealed contract validates all white-box leverage exports"
      (let ((exports (.@ (.@ Edvm core) exports)))
        (check (not (not (validate EdvmScopeType exports))) => #t)
        (check (procedure? (.@ exports edvm-apply-orthogonal-repulsion!)) => #t)
        (check (procedure? (.@ exports edvm-compile-intent-task-circuit)) => #t)
        (check (procedure? (.@ exports edvm-evaluate-compound-thinking-gate)) => #t)
        (check (procedure? (.@ exports edvm-try-l0-dfa-shortcircuit)) => #t)
        (check (procedure? (.@ exports edvm-compose-orthogonal-micro-adapters!)) => #t)))

    (test-case "White-box orthogonal dead-basin repulsion enforces annihilation, reversal, norm invariance & fail-closed guards"
      (reset-whitebox-leverage-metrics!)
      (let* ((d     32)
             (hroot (make-f32vector d 0.0))
             (hbad0 (make-f32vector d 0.0))
             (hbad1 (make-f32vector d 0.0))
             (vbad  (make-f32vector d 0.0)))
        (do ((i 0 (+ i 1))) ((>= i d))
          (f32vector-set! hroot i (fl* 0.1 (exact->inexact (+ i 1))))
          (f32vector-set! hbad0 i (fl+ (f32vector-ref hroot i) (if (< i 8) 2.0 0.05)))
          (f32vector-set! hbad1 i (fl+ (f32vector-ref hroot i) (if (< i 8) 2.4 -0.05))))
        (let ((raw-n (edvm-extract-dead-basin-direction! hroot (vector hbad0 hbad1) vbad)))
          (check (> raw-n 1.0) => #t)
          ;; alpha = 1.0 annihilates dead-basin projection and preserves norm!
          (let ((h1 (f32vector-copy hbad0)))
            (let-values (((ok? pre post n0 n1)
                          (edvm-apply-orthogonal-repulsion! h1 vbad 1.0 renormalize?: #t extra-prompt-toks: 0)))
              (check ok? => #t)
              (check (> pre 0.5) => #t)
              (check (< (flabs post) 1e-4) => #t)
              (check (< (flabs (fl- n1 n0)) 1e-4) => #t)))
          ;; alpha = 2.0 strictly reverses positive dead-basin projection while preserving norm!
          (let ((h2 (f32vector-copy hbad0)))
            (let-values (((ok? pre post n0 n1)
                          (edvm-apply-orthogonal-repulsion! h2 vbad 2.0 renormalize?: #t extra-prompt-toks: 0)))
              (check ok? => #t)
              (check (> pre 0.5) => #t)
              (check (< post -0.5) => #t)
              (check (< (flabs (fl- n1 n0)) 1e-4) => #t)))
          ;; Fail-closed rejections: alpha=0, renormalize?=#f, extra-prompt-toks>0
          (let ((h3 (f32vector-copy hbad0)))
            (let-values (((ok0 _a _b _c _d) (edvm-apply-orthogonal-repulsion! h3 vbad 0.0)))
              (check ok0 => #f))
            (let-values (((ok1 _a _b _c _d) (edvm-apply-orthogonal-repulsion! h3 vbad 1.5 renormalize?: #f)))
              (check ok1 => #f))
            (let-values (((ok2 _a _b _c _d) (edvm-apply-orthogonal-repulsion! h3 vbad 1.5 extra-prompt-toks: 3)))
              (check ok2 => #f))))))

    (test-case "Router-subspace collinearity & UMA-bounded intent task-circuit compiler strictly collapses RAM"
      ;; Build synthetic collinear router matrix [8 x 16]
      (let* ((rows 8) (hd 16)
             (wr   (make-f32vector (* rows hd) 0.0)))
        (do ((r 0 (+ r 1))) ((>= r rows))
          (do ((j 0 (+ j 1))) ((>= j hd))
            (f32vector-set! wr (+ (* r hd) j)
              (fl+ (if (< j 4) 1.0 0.0) (fl* 0.05 (exact->inexact (modulo (+ (* r 7) j) 5)))))))
        (let-values (((mean-c max-c) (edvm-measure-router-subspace-collinearity wr rows hd)))
          (check (> mean-c 0.80) => #t)
          (check (> max-c 0.90) => #t)))
      ;; Compile 40L x 256E skewed topic sediment under 4.5 GiB (4608 MiB) UMA ceiling
      (let* ((nl 40) (ne 256)
             (counts (make-vector nl '())))
        (do ((l 0 (+ l 1))) ((>= l nl))
          (let ((al '()))
            (do ((e 0 (+ e 1))) ((>= e 50))
              (set! al (cons (cons e (if (< e 20) 100 10)) al)))
            (vector-set! counts l al)))
        (let ((plan (edvm-compile-intent-task-circuit
                      counts ne 2640.0 1.88 0.94 uma-budget-mib: 4608.0 mass-target: 0.90)))
          (check (whitebox-task-circuit-plan-admissible? plan) => #t)
          (check (<= (whitebox-task-circuit-plan-active-resident-mib plan) 4608.1) => #t)
          (check (< (whitebox-task-circuit-plan-active-resident-mib plan)
                    (whitebox-task-circuit-plan-full-model-mib plan)) => #t)
          (check (> (whitebox-task-circuit-plan-ram-collapse-ratio plan) 3.5) => #t)
          (check (whitebox-task-circuit-plan-base-core-evicted plan) => 0))))

    (test-case "Compound 105-mnat thinking gate enforces exact-answer fence, DFA-bound L0 & single-wave dominance"
      ;; Valid <think> semantic quotient + circuit risk within 105 mnats
      (let-values (((ok? risk reason) (edvm-evaluate-compound-thinking-gate #t #t #f #f 45 25)))
        (check ok? => #t) (check risk => 70) (check reason => 'admitted))
      ;; Valid DFA-bound L0 short-circuit zeroes circuit risk
      (let-values (((ok? risk reason) (edvm-evaluate-compound-thinking-gate #t #f #t #t 0 80)))
        (check ok? => #t) (check risk => 0) (check reason => 'admitted))
      ;; Reject quotient outside <think> (exact-answer fence)
      (let-values (((ok? _ reason) (edvm-evaluate-compound-thinking-gate #f #t #f #f 10 10)))
        (check ok? => #f) (check reason => 'quotient-forbidden-outside-think))
      ;; Reject unbound L0 tag without DFA binding
      (let-values (((ok? _ reason) (edvm-evaluate-compound-thinking-gate #t #f #t #f 0 10)))
        (check ok? => #f) (check reason => 'l0-requires-dfa-binding))
      ;; Reject conformal ceiling overflow
      (let-values (((ok? _ reason) (edvm-evaluate-compound-thinking-gate #t #t #f #f 80 40)))
        (check ok? => #f) (check reason => 'conformal-risk-exceeded))
      ;; Single-wave batch leverage & L0 DFA short-circuit emission
      (let-values (((dom? mult) (edvm-plan-single-wave-batch-leverage 16 19.85 74.12)))
        (check dom? => #t)
        (check (> mult 4.2) => #t))
      (let ((em (edvm-try-l0-dfa-shortcircuit
                  'algebra '(3 7 28)
                  (lambda (_s) (cons "63" "x=7, y=9, x*y=63")))))
        (check (whitebox-l0-dfa-emission? em) => #t)
        (check (whitebox-l0-dfa-emission-dfa-bound? em) => #t)
        (check (whitebox-l0-dfa-emission-risk-mnats em) => 0)
        (check (whitebox-l0-dfa-emission-dfa-forced-text em) => "FINAL_ANSWER: 63")))

    (test-case "Orthogonal micro-adapter composition & :clan/poo DynamicConfig selective recertification"
      (let* ((n 64)
             (a1 (make-f32vector n 0.0))
             (a2 (make-f32vector n 0.0)))
        (do ((i 0 (+ i 1))) ((>= i n))
          (let ((u (fl* 0.1 (exact->inexact (+ 1 (modulo (* i 13) 17)))))
                (v (fl* 0.1 (exact->inexact (- (modulo (* i 7) 19) 9)))))
            (f32vector-set! a1 i u)
            (f32vector-set! a2 i (fl+ (fl* 0.6 u) (fl* 0.8 v)))))
        (let-values (((ok? raw-c ort-c ret-r)
                      (edvm-compose-orthogonal-micro-adapters! a1 a2 22000000000 4006208)))
          (check ok? => #t)
          (check (> raw-c 0.4) => #t)
          (check (< ort-c 1e-4) => #t)
          (check (> ret-r 0.5) => #t))
        ;; Reject oversized adapter (>1% base model) or duplicated base weights
        (let-values (((ok-big _a _b _c)
                      (edvm-compose-orthogonal-micro-adapters! a1 a2 1000000 50000)))
          (check ok-big => #f))
        (let-values (((ok-dup _a _b _c)
                      (edvm-compose-orthogonal-micro-adapters! a1 a2 22000000000 4006208 base-duplicated?: #t)))
          (check ok-dup => #f)))
      ;; Synthesize DynamicConfig & verify selective recertification framing
      (let* ((counts (vector '((0 . 100) (1 . 80) (2 . 20)) '((3 . 90) (4 . 70) (5 . 15))))
             (plan   (edvm-compile-intent-task-circuit counts 128 2200.0 3.0 1.5 uma-budget-mib: 4608.0))
             (cfg1   (edvm-synthesize-whitebox-dynamic-config plan repulsion-alpha: 1.5 mcone-batch-width: 8 adapter-bytes: 4006208))
             (cfg2   (edvm-synthesize-whitebox-dynamic-config plan repulsion-alpha: 2.0 mcone-batch-width: 16 adapter-bytes: 4006208)))
        (let-values (((ok? changed? slots) (edvm-recertify-whitebox-dynamic-config! cfg1 cfg2)))
          (check ok? => #t)
          (check changed? => #t)
          (check (pair? slots) => #t))))))
