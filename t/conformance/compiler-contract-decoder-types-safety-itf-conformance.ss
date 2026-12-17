;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/contract-decoder/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/contract-decoder/objects
        :tao3k/kontinuum/compiler/contract-decoder/types)

(include "conformance-funflow-runner.ss")

(def (%mode-for-code mc)
  (if (fx= mc 0) 'kontinuum-structural-poo 'vllm-generate-then-retry))

(def (%mk-valid-plan)
  (.o budget: 100 steps: (list (.o name: "fetch" cost: 30))))

(def (%mk-report mode acc? src poo gen wst msk btrk kvr stats)
  (make-decode-report mode acc? src poo gen wst msk btrk kvr stats "sha256:plan-dsl"))

(.def (CompilerContractDecoderTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-contract-decoder-types-safety"
  source-path:          "compiler/contract-decoder/types.ss"
  boundary-probe-id:    "compiler-contract-decoder-types-safety:bounds"
  concurrency-probe-id: "compiler-contract-decoder-types-safety:p8-storm"
  attack-probe-id:      "compiler-contract-decoder-types-safety:attack:waste-overflow-or-bad-mode"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((mc   (cf-jint (cf-jref st "modeCode")))
           (acc? (cf-jbool (cf-jref st "accepted")))
           (gen  (cf-jint (cf-jref st "tokensGenerated")))
           (wst  (cf-jint (cf-jref st "tokensWasted")))
           (pct  (cf-jint (cf-jref st "wastePct")))
           (zl?  (cf-jbool (cf-jref st "zeroLeak")))
           (mode (%mode-for-code mc))
           (src  (if acc? "plan { budget = 100; step fetch = 30; }" ""))
           (poo  (if acc? (%mk-valid-plan) #f))
           (rep  (%mk-report mode acc? src poo gen wst 1 1 2 '()))
           (al   `((sql-accepted? . ,acc?) (waste-reduction-pct . ,pct) (zero-leak? . ,zl?))))
      (cf-assert-true! "replay-mode-valid" (decode-report-mode-valid? mode))
      (cf-assert-true! "replay-report-coherent" (element? DecodeReportType rep))
      (cf-assert-true! "replay-sql-alist-valid" (element? SqlRollbackAlist al))))

  boundary-check!:
  (lambda ()
    (let ((empty-sym (string->symbol ""))
          (valid-plan (%mk-valid-plan)))
      ;; 1. Closed decode-report mode O(1) eq? set
      (cf-assert-true! "mode-kont" (decode-report-mode-valid? 'kontinuum-structural-poo))
      (cf-assert-true! "mode-vllm" (decode-report-mode-valid? 'vllm-generate-then-retry))
      (cf-assert-false! "mode-unknown" (decode-report-mode-valid? 'unknown-mode))
      (cf-assert-false! "mode-nonsym" (decode-report-mode-valid? "kontinuum-structural-poo"))

      ;; 2. ParseArtifactValue single-pass validator
      (cf-assert-true! "pa-valid" (element? ParseArtifactValue '((status . ok) (events . ()))))
      (cf-assert-false! "pa-empty" (parse-artifact-value-valid? '()))
      (cf-assert-false! "pa-improper" (parse-artifact-value-valid? '((status . ok) . 1)))
      (cf-assert-false! "pa-nonpair-entry" (parse-artifact-value-valid? '(42 (status . ok))))
      (cf-assert-false! "pa-empty-key" (parse-artifact-value-valid? `((,empty-sym . 1) (status . ok))))
      (cf-assert-false! "pa-bad-status-val" (parse-artifact-value-valid? '((status . 99))))
      (cf-assert-false! "pa-empty-status-val" (parse-artifact-value-valid? `((status . ,empty-sym))))
      (cf-assert-false! "pa-missing-status" (parse-artifact-value-valid? '((events . ()))))

      ;; 3. DiagnosticList & TerminalList & ModelStepFn
      (cf-assert-true! "diag-empty" (element? DiagnosticList '()))
      (cf-assert-true! "diag-valid" (element? DiagnosticList '(syntax-error (budget-exceeded 10))))
      (cf-assert-false! "diag-nonlist" (diagnostic-list-valid? 42))
      (cf-assert-false! "diag-empty-sym" (diagnostic-list-valid? (list empty-sym)))
      (cf-assert-false! "diag-bad-pair" (diagnostic-list-valid? '((123 456))))
      (cf-assert-false! "diag-scalar" (diagnostic-list-valid? '(99)))

      (cf-assert-true! "term-empty" (element? TerminalList '()))
      (cf-assert-true! "term-valid" (element? TerminalList '(identifier "plan" (literal "step"))))
      (cf-assert-false! "term-nonlist" (terminal-list-valid? 42))
      (cf-assert-false! "term-empty-str" (terminal-list-valid? '("")))
      (cf-assert-false! "term-empty-sym" (terminal-list-valid? (list empty-sym)))
      (cf-assert-false! "term-bad-pair" (terminal-list-valid? '((99 "x"))))
      (cf-assert-false! "term-scalar" (terminal-list-valid? '(7)))
      (cf-assert-true! "step-fn-valid" (element? ModelStepFn (lambda (_p _b) '())))
      (cf-assert-false! "step-fn-bad" (element? ModelStepFn 42))

      ;; 4. DecodeReportType conservation & acceptance coherence
      (cf-assert-true! "rep-accepted-ok"
        (element? DecodeReportType
          (%mk-report 'kontinuum-structural-poo #t "plan { budget = 100; step fetch = 30; }"
                      valid-plan 20 0 0 0 0 '())))
      (cf-assert-true! "rep-unaccepted-eq-boundary"
        (decode-report-coherent?
          (%mk-report 'vllm-generate-then-retry #f "" #f 10 10 0 1 2 '())))
      (cf-assert-true! "rep-zero-gen-unaccepted"
        (decode-report-coherent?
          (%mk-report 'vllm-generate-then-retry #f "" #f 0 0 0 0 0 '())))
      (cf-assert-false! "rep-non-struct" (decode-report-coherent? 'not-a-report))
      (cf-assert-false! "rep-bad-mode"
        (decode-report-coherent? (%mk-report 'bad #f "" #f 10 0 0 0 0 '())))
      (cf-assert-false! "rep-neg-gen"
        (decode-report-coherent? (%mk-report 'kontinuum-structural-poo #f "" #f -1 0 0 0 0 '())))
      (cf-assert-false! "rep-neg-wst"
        (decode-report-coherent? (%mk-report 'kontinuum-structural-poo #f "" #f 10 -1 0 0 0 '())))
      (cf-assert-false! "rep-wst-gt-gen"
        (decode-report-coherent? (%mk-report 'kontinuum-structural-poo #f "" #f 10 11 0 0 0 '())))
      (cf-assert-false! "rep-neg-msk"
        (decode-report-coherent? (%mk-report 'kontinuum-structural-poo #f "" #f 10 2 -1 0 0 '())))
      (cf-assert-false! "rep-neg-btrk"
        (decode-report-coherent? (%mk-report 'kontinuum-structural-poo #f "" #f 10 2 0 -1 0 '())))
      (cf-assert-false! "rep-neg-kvr"
        (decode-report-coherent? (%mk-report 'kontinuum-structural-poo #f "" #f 10 2 0 0 -1 '())))
      (cf-assert-false! "rep-acc-empty-src"
        (decode-report-coherent? (%mk-report 'kontinuum-structural-poo #t "" valid-plan 10 0 0 0 0 '())))
      (cf-assert-false! "rep-acc-bad-poo"
        (decode-report-coherent? (%mk-report 'kontinuum-structural-poo #t "plan {}" #f 10 0 0 0 0 '())))

      ;; 5. Single-pass rollback benchmark alists
      (cf-assert-true! "adv-ok-0"
        (element? AdversarialBenchmarkAlist '((kontinuum-accepted? . #t) (waste-reduction-pct . 0) (extra . 1))))
      (cf-assert-true! "adv-ok-100"
        (element? AdversarialBenchmarkAlist '((kontinuum-accepted? . #f) (waste-reduction-pct . 100))))
      (cf-assert-true! "sql-ok"
        (element? SqlRollbackAlist '((sql-accepted? . #t) (waste-reduction-pct . 85) (zero-leak? . #t))))
      (cf-assert-true! "json-ok"
        (element? JsonPlusRollbackAlist '((json-plus-accepted? . #t) (waste-reduction-pct . 90) (zero-leak? . #t))))
      (cf-assert-true! "ts-ok"
        (element? TypeScriptRollbackAlist '((ts-accepted? . #t) (waste-reduction-pct . 80) (zero-leak? . #f))))
      (cf-assert-false! "rb-empty" (rollback-benchmark-alist-valid? '() 'sql-accepted? #t))
      (cf-assert-false! "rb-improper"
        (rollback-benchmark-alist-valid? '((sql-accepted? . #t) . 1) 'sql-accepted? #f))
      (cf-assert-false! "rb-nonpair-entry"
        (rollback-benchmark-alist-valid? '(42 (sql-accepted? . #t)) 'sql-accepted? #f))
      (cf-assert-false! "rb-empty-key"
        (rollback-benchmark-alist-valid? `((,empty-sym . 1) (sql-accepted? . #t) (waste-reduction-pct . 50)) 'sql-accepted? #f))
      (cf-assert-false! "rb-nonbool-acc"
        (rollback-benchmark-alist-valid? '((sql-accepted? . 1) (waste-reduction-pct . 50) (zero-leak? . #t)) 'sql-accepted? #t))
      (cf-assert-false! "rb-pct-neg"
        (rollback-benchmark-alist-valid? '((sql-accepted? . #t) (waste-reduction-pct . -1) (zero-leak? . #t)) 'sql-accepted? #t))
      (cf-assert-false! "rb-pct-gt100"
        (rollback-benchmark-alist-valid? '((sql-accepted? . #t) (waste-reduction-pct . 101) (zero-leak? . #t)) 'sql-accepted? #t))
      (cf-assert-false! "rb-pct-float"
        (rollback-benchmark-alist-valid? '((sql-accepted? . #t) (waste-reduction-pct . 50.0) (zero-leak? . #t)) 'sql-accepted? #t))
      (cf-assert-false! "rb-missing-zl"
        (rollback-benchmark-alist-valid? '((sql-accepted? . #t) (waste-reduction-pct . 50)) 'sql-accepted? #t))
      (cf-assert-false! "rb-nonbool-zl"
        (rollback-benchmark-alist-valid? '((sql-accepted? . #t) (waste-reduction-pct . 50) (zero-leak? . 1)) 'sql-accepted? #t))
      (cf-assert-false! "rb-missing-acc"
        (rollback-benchmark-alist-valid? '((waste-reduction-pct . 50) (zero-leak? . #t)) 'sql-accepted? #t))
      (cf-assert-false! "rb-missing-pct"
        (rollback-benchmark-alist-valid? '((sql-accepted? . #t) (zero-leak? . #t)) 'sql-accepted? #t))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((mode (%mode-for-code (fxmodulo (fx+ tid iter) 2)))
           (rep  (%mk-report mode #t "plan { budget = 100; step fetch = 30; }"
                             (%mk-valid-plan) 20 4 1 1 2 '())))
      (cf-assert-true! "w-mode" (decode-report-mode-valid? mode))
      (cf-assert-true! "w-rep" (decode-report-coherent? rep))
      (cf-assert-true! "w-rb"
        (rollback-benchmark-alist-valid?
          '((sql-accepted? . #t) (waste-reduction-pct . 80) (zero-leak? . #t))
          'sql-accepted? #t))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((gen (cf-jint (cf-jref final-st "tokensGenerated")))
           (wst (cf-jint (cf-jref final-st "tokensWasted")))
           (pct (cf-jint (cf-jref final-st "wastePct")))
           (bad-rep (%mk-report 'forged-mode #t "" #f gen wst 0 0 0 '()))
           (bad-al  `((sql-accepted? . #t) (waste-reduction-pct . ,pct) (zero-leak? . #f))))
      (cf-assert-false! "attack-bad-mode" (decode-report-mode-valid? 'forged-mode))
      (cf-assert-false! "attack-bad-report" (decode-report-coherent? bad-rep))
      (cf-assert-false! "attack-bad-alist" (rollback-benchmark-alist-valid? bad-al 'sql-accepted? #t)))))

(def (main . args)
  (conformance-funflow-main! CompilerContractDecoderTypesSpec. args))
