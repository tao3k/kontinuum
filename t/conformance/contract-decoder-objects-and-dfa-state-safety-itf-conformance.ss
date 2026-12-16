;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/contract-decoder/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/type element?)
        (only-in :gerbil-parser/src/runtime/artifact parse-artifact-success?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/compiler-exec-capability
        :tao3k/kontinuum/compiler/contract-decoder/objects)

(include "conformance-funflow-runner.ss")

;; Pure-Scheme hermetic continuation + KV pool capabilities (zero runtime/C deps)
(defstruct mock-backtrack (payload) final: #t)
(defstruct mock-kv-pool (name) final: #t)
(def *mock-prompt-stack* (make-parameter '()))

(def (with-mock-decoder-caps thunk)
  (let ((cont-cap
         (make-compiler-continuation-capability
           'mock-cont
           (lambda (body-thunk)
             (call/cc
               (lambda (k)
                 (parameterize ((*mock-prompt-stack* (cons k (*mock-prompt-stack*))))
                   (body-thunk)))))
           (lambda (payload)
             (let ((stk (*mock-prompt-stack*)))
               (if (pair? stk)
                 ((car stk) (make-mock-backtrack payload))
                 (make-mock-backtrack payload))))
           mock-backtrack?))
        (kv-cap
         (make-compiler-recurrent-kv-capability
           'mock-kv
           mock-kv-pool?
           (lambda (_pool) '())
           (lambda (st) (append st '()))
           (lambda (st tok) (append st (list tok)))
           (lambda (st) (length st))
           (lambda (st) st)
           (lambda (_pool) '((free . 64) (used . 0))))))
    (with-compiler-continuation-capability cont-cap
      (lambda ()
        (with-compiler-recurrent-kv-capability kv-cap thunk)))))

(def (make-plan-src budget steps-alist)
  (let lp ((xs steps-alist) (acc (string-append "plan { budget = " (number->string budget) ";")))
    (if (null? xs)
      (string-append acc " }")
      (lp (cdr xs)
          (string-append acc " step " (caar xs) " = " (number->string (cdar xs)) ";")))))

(.def (ContractDecoderObjectsSpec. @ ConformanceFunflowSpec.)
  target-name:          "contract-decoder-objects-and-dfa-state-safety"
  source-path:          "compiler/contract-decoder/objects.ss"
  boundary-probe-id:    "contract-decoder-objects-and-dfa-state-safety:plan-poo-lr-mask-projection-and-rollback-bounds"
  concurrency-probe-id: "contract-decoder-objects-and-dfa-state-safety:concurrent-8thread-parse-project-and-validate-storm"
  attack-probe-id:      "contract-decoder-objects-and-dfa-state-safety:attack:empty-step-duplicate-name-or-budget-overflow-bypass"
  worker-threads:       8
  worker-iters:         6

  replay-state!:
  (lambda (st)
    (let ((b  (cf-jint (cf-jref st "budgetLimit")))
          (sc (cf-jint (cf-jref st "stepCount")))
          (tc (cf-jint (cf-jref st "totalCost")))
          (dn (cf-jint (cf-jref st "duplicateNames")))
          (en (cf-jint (cf-jref st "emptyNames"))))
      (cf-assert-true! "trace-budget-range" (and (fx>= b 1) (fx<= b 1000)))
      (cf-assert-true! "trace-step-pos" (fx>= sc 1))
      (cf-assert-true! "trace-cost-le-budget" (and (fx>= tc 1) (fx<= tc b)))
      (cf-assert-eq! "trace-zero-dup" dn 0)
      (cf-assert-eq! "trace-zero-empty" en 0)
      (let* ((base-c (fxmax 1 (fxquotient tc sc)))
             (rem-c  (fx- tc (fx* base-c (fx- sc 1))))
             (steps  (let lp ((i 0) (acc '()))
                       (if (fx>= i sc)
                         (reverse acc)
                         (lp (fx+ i 1)
                             (cons (cons (string-append "s" (number->string i))
                                         (if (fx= i (fx- sc 1)) (fxmax 1 rem-c) base-c))
                                   acc)))))
             (art    (parse-plan-source (make-plan-src b steps))))
        (cf-assert-true! "trace-parse-ok" (parse-artifact-success? art))
        (let ((poo (project-plan-poo art)))
          (cf-assert-eq! "trace-validate-ok" (validate-plan-poo poo) '())))))

  boundary-check!:
  (lambda ()
    ;; 1. Structural + dependent POO validation boundaries
    (let ((ok-poo (.o budget: 100 steps: (list (.o name: "a" cost: 40) (.o name: "b" cost: 60))))
          (over-poo (.o budget: 100 steps: (list (.o name: "a" cost: 40) (.o name: "b" cost: 61))))
          (dup-poo (.o budget: 100 steps: (list (.o name: "a" cost: 20) (.o name: "a" cost: 30))))
          (empty-steps (.o budget: 100 steps: '()))
          (empty-name (.o budget: 100 steps: (list (.o name: "" cost: 10))))
          (zero-budget (.o budget: 0 steps: (list (.o name: "a" cost: 10))))
          (huge-budget (.o budget: 1001 steps: (list (.o name: "a" cost: 10))))
          (zero-cost (.o budget: 100 steps: (list (.o name: "a" cost: 0))))
          (huge-cost (.o budget: 1000 steps: (list (.o name: "a" cost: 1001)))))
      (cf-assert-eq! "ok-poo-valid" (validate-plan-poo ok-poo) '())
      (cf-assert-true! "exact-1000-valid"
        (null? (validate-plan-poo (.o budget: 1000 steps: (list (.o name: "x" cost: 1000))))))
      (cf-assert-true! "over-budget-issue" (pair? (validate-plan-poo over-poo)))
      (cf-assert-true! "dup-name-issue" (pair? (validate-plan-poo dup-poo)))
      (cf-assert-true! "empty-steps-rejected" (not (element? PlanBudgetContract empty-steps)))
      (cf-assert-true! "empty-name-rejected" (not (element? PlanBudgetContract empty-name)))
      (cf-assert-true! "zero-budget-rejected" (pair? (validate-plan-poo zero-budget)))
      (cf-assert-true! "huge-budget-rejected" (pair? (validate-plan-poo huge-budget)))
      (cf-assert-true! "zero-cost-rejected" (pair? (validate-plan-poo zero-cost)))
      (cf-assert-true! "huge-cost-rejected" (pair? (validate-plan-poo huge-cost)))
      (cf-assert-true! "non-obj-rejected" (pair? (validate-plan-poo #f))))
    ;; 2. Parse + project + rejected parse error
    (let ((good-art (parse-plan-source "plan { budget = 100; step fetch = 30; step verify = 50; }"))
          (bad-art  (parse-plan-source "plan { broken }")))
      (cf-assert-true! "good-art-ok" (parse-artifact-success? good-art))
      (cf-assert-true! "bad-art-fail" (not (parse-artifact-success? bad-art)))
      (cf-assert-true! "project-bad-errors" (cf-rejects-error? (lambda () (project-plan-poo bad-art))))
      (let ((poo (project-plan-poo good-art)))
        (cf-assert-eq! "proj-budget" (.@ poo budget) 100)
        (cf-assert-eq! "proj-steps-len" (length (.@ poo steps)) 2)
        (cf-assert-eq! "proj-valid" (validate-plan-poo poo) '())))
    ;; 3. LR terminal masking boundaries
    (let ((t0 (lr-allowed-terminals-for-prefix '()))
          (t1 (lr-allowed-terminals-for-prefix '("plan")))
          (t2 (lr-allowed-terminals-for-prefix '("plan" "{" "budget" "="))))
      (cf-assert-true! "t0-allows-plan" (token-allowed-by-lr? "plan" t0))
      (cf-assert-true! "t0-rejects-junk" (not (token-allowed-by-lr? "JUNK" t0)))
      (cf-assert-true! "t0-rejects-empty" (not (token-allowed-by-lr? "" t0)))
      (cf-assert-true! "t1-allows-lbrace" (token-allowed-by-lr? "{" t1))
      (cf-assert-true! "t1-rejects-semi" (not (token-allowed-by-lr? ";" t1)))
      (cf-assert-true! "t2-allows-number" (token-allowed-by-lr? "42" t2))
      (cf-assert-true! "tbad-rejects"
        (cf-rejects-error? (lambda () (lr-allowed-terminals-for-prefix '("BOGUS"))))))
    ;; 4. Full structural contract decoder + baseline + adversarial benchmark under hermetic caps
    (with-mock-decoder-caps
      (lambda ()
        (let ((kp (make-mock-kv-pool 'kont))
              (bp (make-mock-kv-pool 'base)))
          (cf-assert-true! "reject-nonpos-max-steps"
            (cf-rejects-error? (lambda () (decode-with-structural-contract kp (lambda (_p _b) '()) 0))))
          (let ((bench (run-adversarial-contract-benchmark kp bp)))
            (cf-assert-eq! "bench-accepted" (cdr (assq 'kontinuum-accepted? bench)) #t)
            (cf-assert-true! "bench-masked-pos" (fx> (cdr (assq 'kontinuum-syntax-masks bench)) 0))
            (cf-assert-true! "bench-backtracks-pos" (fx>= (cdr (assq 'kontinuum-backtracks bench)) 2))
            (cf-assert-true! "bench-wasted-pos" (fx> (cdr (assq 'kontinuum-wasted bench)) 0))
            (cf-assert-true! "bench-cuts-waste"
              (fx< (cdr (assq 'kontinuum-wasted bench)) (cdr (assq 'baseline-wasted bench)))))
          (let ((empty-base (baseline-generate-then-retry bp '())))
            (cf-assert-eq! "empty-base-rejected" (decode-report-accepted? empty-base) #f))))))

  properties:
  (list
    (cf-property 'valid-plan-parse-project-roundtrip
      (gen-fixnum-range 10 900)
      (lambda (_spec b)
        (let* ((c1 (fxmax 1 (fxquotient b 3)))
               (c2 (fxmax 1 (fxquotient b 4)))
               (art (parse-plan-source (make-plan-src b (list (cons "alpha" c1) (cons "beta" c2))))))
          (and (parse-artifact-success? art)
               (let ((poo (project-plan-poo art)))
                 (and (fx= (.@ poo budget) b)
                      (null? (validate-plan-poo poo)))))))
      trials: 30 seed: 30101)
    (cf-property 'over-budget-plan-always-rejected
      (gen-fixnum-range 1 500)
      (lambda (_spec b)
        (let* ((c1 (fxmin 1000 (fx+ b 1)))
               (poo (.o budget: b steps: (list (.o name: "over" cost: c1)))))
          (pair? (validate-plan-poo poo))))
      trials: 30 seed: 30102))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid k)
    (let* ((b   (fx+ 50 (fx* (fx+ tid 1) 10)))
           (c1  (fx+ 10 (fxmodulo k 15)))
           (c2  (fx+ 10 (fxmodulo (fx+ tid k) 15)))
           (art (parse-plan-source (make-plan-src b (list (cons "s1" c1) (cons "s2" c2))))))
      (cf-assert-true! "w-parse-ok" (parse-artifact-success? art))
      (cf-assert-eq! "w-validate-ok" (validate-plan-poo (project-plan-poo art)) '())
      (cf-assert-true! "w-lr-ok"
        (token-allowed-by-lr? "plan" (lr-allowed-terminals-for-prefix '())))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((b  (cf-jint (cf-jref final-st "budgetLimit")))
          (tc (cf-jint (cf-jref final-st "totalCost")))
          (dn (cf-jint (cf-jref final-st "duplicateNames")))
          (en (cf-jint (cf-jref final-st "emptyNames"))))
      (let ((bad-over (.o budget: b steps: (list (.o name: "a" cost: (fxmin 1000 tc)))))
            (bad-dup  (.o budget: b steps: (list (.o name: "a" cost: 10) (.o name: "a" cost: 10))))
            (bad-emp  (.o budget: b steps: (list (.o name: "" cost: 10)))))
        (and (or (fx> tc b) (fx> dn 0) (fx> en 0))
             (pair? (validate-plan-poo bad-over))
             (pair? (validate-plan-poo bad-dup))
             (pair? (validate-plan-poo bad-emp)))))))

(def (main . args)
  (conformance-funflow-main! ContractDecoderObjectsSpec. args))
