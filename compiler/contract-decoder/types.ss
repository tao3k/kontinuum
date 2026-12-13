;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type Type. Function. Record String List)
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
        ContractDecoderScopeType)

(define-type (ParseArtifactValue @ Type.)
  .element?: (lambda (v) (and (list? v) (assq 'status v) #t)))

(define-type (DiagnosticList @ Type.)
  .element?: list?)

(define-type (TerminalList @ Type.)
  .element?: list?)

(define-type (ModelStepFn @ Type.)
  .element?: procedure?)

(define-type (DecodeReportType @ Type.)
  .element?: decode-report?)

(define-type (AdversarialBenchmarkAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'kontinuum-accepted? v)
                    (assq 'waste-reduction-pct v)
                    #t)))

(define-type (SqlRollbackAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'sql-accepted? v)
                    (assq 'waste-reduction-pct v)
                    (assq 'zero-leak? v)
                    #t)))

(define-type (JsonPlusRollbackAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'json-plus-accepted? v)
                    (assq 'waste-reduction-pct v)
                    (assq 'zero-leak? v)
                    #t)))

(define-type (TypeScriptRollbackAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'ts-accepted? v)
                    (assq 'waste-reduction-pct v)
                    (assq 'zero-leak? v)
                    #t)))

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
