;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Type Type. Function. Record String List element?)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/compiler-exec-capability CompilerKvPoolHandleType)
        "./objects.ss")
(export ParseArtifactValue
        DiagnosticList
        TerminalList
        ModelStepFn
        DecodeReportType
        AdversarialBenchmarkAlist
        SqlRollbackAlist
        JsonPlusRollbackAlist
        TypeScriptRollbackAlist
        ContractDecoderContractsType
        ContractDecoderScopeType
        decode-report-mode-valid?
        parse-artifact-value-valid?
        diagnostic-list-valid?
        terminal-list-valid?
        decode-report-coherent?
        rollback-benchmark-alist-valid?)

;; Load-time immutable O(1) `eq?` mode set (zero runtime mutation, lock-free multicore safe).
(def +decode-report-mode-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'kontinuum-structural-poo #t)
    (hash-put! ht 'vllm-generate-then-retry #t)
    ht))

(def (%non-empty-symbol? x) => :boolean
  (if (and (symbol? x) (fx> (string-length (symbol->string x)) 0)) #t #f))

(def (decode-report-mode-valid? mode) => :boolean
  (if (and (symbol? mode) (hash-get +decode-report-mode-set+ mode)) #t #f))

;; Single-pass zero-alloc ParseArtifact alist validator: proper list of `(sym . val)` pairs
;; with a non-empty symbol `'status` entry.
(def (parse-artifact-value-valid? v) => :boolean
  (if (and (pair? v)
           (let lp ((xs v) (seen-status? #f))
             (cond
               ((null? xs) seen-status?)
               ((not (pair? xs)) #f)
               (else
                 (let ((entry (car xs)))
                   (if (and (pair? entry) (%non-empty-symbol? (car entry)))
                     (if (eq? (car entry) 'status)
                       (and (%non-empty-symbol? (cdr entry))
                            (lp (cdr xs) #t))
                       (lp (cdr xs) seen-status?))
                     #f))))))
    #t #f))

(def (diagnostic-list-valid? v) => :boolean
  (if (and (list? v)
           (let lp ((xs v))
             (cond
               ((null? xs) #t)
               (else
                 (let ((d (car xs)))
                   (and (or (%non-empty-symbol? d)
                            (and (pair? d) (%non-empty-symbol? (car d))))
                        (lp (cdr xs))))))))
    #t #f))

(def (terminal-list-valid? v) => :boolean
  (if (and (list? v)
           (let lp ((xs v))
             (cond
               ((null? xs) #t)
               (else
                 (let ((t (car xs)))
                   (and (or (%non-empty-symbol? t)
                            (and (string? t) (fx> (string-length t) 0))
                            (and (pair? t) (%non-empty-symbol? (car t))))
                        (lp (cdr xs))))))))
    #t #f))

;; Zero-alloc O(1) conservation & coherence validator for `decode-report`:
;;   1. Closed mode in `+decode-report-mode-set+`
;;   2. All token/backtrack/KV counters are non-negative fixnums
;;   3. Conservation law: `tokens-wasted <= tokens-generated`
;;   4. Acceptance coherence: `accepted? = #t` requires non-empty `final-source`
;;      and a structurally valid `PlanBudgetContract` object in `plan-poo`.
(def (decode-report-coherent? r) => :boolean
  (if (and (decode-report? r)
           (decode-report-mode-valid? (decode-report-mode r))
           (boolean? (decode-report-accepted? r))
           (string? (decode-report-final-source r))
           (list? (decode-report-kv-pool-stats r))
           (let ((gen  (decode-report-tokens-generated r))
                 (wst  (decode-report-tokens-wasted r))
                 (msk  (decode-report-syntax-masked-count r))
                 (btrk (decode-report-contract-backtracks r))
                 (kvr  (decode-report-kv-blocks-reclaimed r)))
             (and (fixnum? gen)  (fx>= gen 0)
                  (fixnum? wst)  (fx>= wst 0)
                  (fx<= wst gen)
                  (fixnum? msk)  (fx>= msk 0)
                  (fixnum? btrk) (fx>= btrk 0)
                  (fixnum? kvr)  (fx>= kvr 0)))
           (or (not (decode-report-accepted? r))
               (and (fx> (string-length (decode-report-final-source r)) 0)
                    (element? PlanBudgetContract (decode-report-plan-poo r)))))
    #t #f))

;; Single-pass zero-alloc O(N) rollback benchmark alist validator (replaces 3x `assq` scans).
;; Verifies proper `(symbol . value)` pairs, boolean accepted/zero-leak flags,
;; and exact fixnum `waste-reduction-pct` in `[0, 100]`.
(def (rollback-benchmark-alist-valid? v (accepted-key : :symbol) (require-zero-leak? : :boolean)) => :boolean
  (if (and (pair? v)
           (let lp ((xs v) (seen-acc? #f) (seen-pct? #f) (seen-zl? (not require-zero-leak?)))
             (cond
               ((null? xs) (and seen-acc? seen-pct? seen-zl?))
               ((not (pair? xs)) #f)
               (else
                 (let ((entry (car xs)))
                   (if (not (and (pair? entry) (%non-empty-symbol? (car entry))))
                     #f
                     (let ((k (car entry))
                           (val (cdr entry)))
                       (cond
                         ((eq? k accepted-key)
                          (and (boolean? val) (lp (cdr xs) #t seen-pct? seen-zl?)))
                         ((eq? k 'waste-reduction-pct)
                          (and (fixnum? val) (fx>= val 0) (fx<= val 100)
                               (lp (cdr xs) seen-acc? #t seen-zl?)))
                         ((and require-zero-leak? (eq? k 'zero-leak?))
                          (and (boolean? val) (lp (cdr xs) seen-acc? seen-pct? #t)))
                         (else
                           (lp (cdr xs) seen-acc? seen-pct? seen-zl?))))))))))
    #t #f))

(define-type (ParseArtifactValue @ Type.)
  .element?: parse-artifact-value-valid?)

(define-type (DiagnosticList @ Type.)
  .element?: diagnostic-list-valid?)

(define-type (TerminalList @ Type.)
  .element?: terminal-list-valid?)

(define-type (ModelStepFn @ Type.)
  .element?: procedure?)

(define-type (DecodeReportType @ Type.)
  .element?: decode-report-coherent?)

(define-type (AdversarialBenchmarkAlist @ Type.)
  .element?: (lambda (v) (rollback-benchmark-alist-valid? v 'kontinuum-accepted? #f)))

(define-type (SqlRollbackAlist @ Type.)
  .element?: (lambda (v) (rollback-benchmark-alist-valid? v 'sql-accepted? #t)))

(define-type (JsonPlusRollbackAlist @ Type.)
  .element?: (lambda (v) (rollback-benchmark-alist-valid? v 'json-plus-accepted? #t)))

(define-type (TypeScriptRollbackAlist @ Type.)
  .element?: (lambda (v) (rollback-benchmark-alist-valid? v 'ts-accepted? #t)))

(define-type ContractDecoderContractsType
  (.cc (Record plan-step: [Type]
               plan-budget: [Type])
       sealed: #t))

(define-type ContractDecoderScopeType
  (.cc (Record parse-plan-source: [(.cc Function. inputs: [String] outputs: [ParseArtifactValue])]
               project-plan-poo: [(.cc Function. inputs: [ParseArtifactValue] outputs: [PlanBudgetContract])]
               validate-plan-poo: [(.cc Function. inputs: [PlanBudgetContract] outputs: [DiagnosticList])]
               lr-allowed-terminals-for-prefix: [(.cc Function. inputs: [(List String)] outputs: [TerminalList])]
               decode-with-structural-contract: [(.cc Function. inputs: [CompilerKvPoolHandleType ModelStepFn] optional: [Integer] outputs: [DecodeReportType])]
               baseline-generate-then-retry: [(.cc Function. inputs: [CompilerKvPoolHandleType (List (List String))] outputs: [DecodeReportType])]
               run-adversarial-contract-benchmark: [(.cc Function. inputs: [CompilerKvPoolHandleType CompilerKvPoolHandleType] outputs: [AdversarialBenchmarkAlist])]
               run-dependent-sql-rollback-benchmark: [(.cc Function. inputs: [CompilerKvPoolHandleType] outputs: [SqlRollbackAlist])]
               run-dependent-json-plus-rollback-benchmark: [(.cc Function. inputs: [CompilerKvPoolHandleType] outputs: [JsonPlusRollbackAlist])]
               run-dependent-typescript-rollback-benchmark: [(.cc Function. inputs: [CompilerKvPoolHandleType] outputs: [TypeScriptRollbackAlist])]
               contracts: [ContractDecoderContractsType])
       identity: 'contract-decoder/scope
       sealed: #t))

(for-each force-object
          (list ParseArtifactValue DiagnosticList TerminalList ModelStepFn DecodeReportType
                AdversarialBenchmarkAlist SqlRollbackAlist JsonPlusRollbackAlist
                TypeScriptRollbackAlist ContractDecoderContractsType ContractDecoderScopeType))
