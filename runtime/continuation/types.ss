;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; POO type contracts for Kontinuum's delimited continuation & composable
;;; inference control runtime (multi-prompt tags, continuation marks,
;;; continuation barriers, lock-free 3-state one-shot guards, MCTS tree
;;; search, and semantic rollback).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record String List Bool Or Exactly Object)
        (only-in :clan/poo/number Integer))
(export (struct-out prompt-tag)
        (struct-out decode-effect)
        (struct-out fork-effect)
        (struct-out suspend-effect)
        (struct-out backtrack-effect)
        (struct-out rollback-checkpoint)
        (struct-out oneshot-guard)
        (struct-out mcts-search-report)
        (struct-out semantic-rollback-report)
        (struct-out nested-control-report)
        ContinuationBackendSymbol
        OneShotStateSymbol
        ProcedureValue
        PromptTagValue
        EffectValue
        BranchList
        ReasonValue
        SymbolValue
        MarkValue
        MarkList
        OneshotGuardValue
        MctsSearchReportValue
        SemanticRollbackReportValue
        NestedControlReportValue
        ContinuationScopeType)

(defstruct prompt-tag
  ((name  : :symbol)
   (token : :pair))
  id: tao3k/kontinuum#prompt-tag
  transparent: #t
  final: #t)

(defstruct decode-effect
  ((candidates : :list)
   (k          : :procedure))
  id: tao3k/kontinuum#decode-effect
  transparent: #t
  final: #t)

(defstruct fork-effect
  ((branches : :list)
   (k        : :procedure))
  id: tao3k/kontinuum#fork-effect
  transparent: #t
  final: #t)

(defstruct suspend-effect
  ((tool-name : :string)
   (payload   : :t)
   (eta-ms    : :integer)
   (k         : :procedure))
  id: tao3k/kontinuum#suspend-effect
  transparent: #t
  final: #t)

(defstruct backtrack-effect
  ((reason : :t))
  id: tao3k/kontinuum#backtrack-effect
  transparent: #t
  final: #t)

(defstruct rollback-checkpoint
  ((step-index : :fixnum)
   (seq-handle : :t)
   (k          : :procedure))
  id: tao3k/kontinuum#rollback-checkpoint
  transparent: #t
  final: #t)

;;; 3-state lock-free SRFI-230 one-shot guard (0=LIVE, 1=CONSUMED, 2=MULTISHOT_COW).
(defstruct oneshot-guard
  ((consumed-box : :t)
   (k            : :procedure))
  id: tao3k/kontinuum#oneshot-guard
  transparent: #t
  final: #t)

(defstruct mcts-search-report
  ((expanded-nodes   : :fixnum)
   (pruned-branches  : :fixnum)
   (surviving-leaves : :fixnum)
   (logical-blocks   : :fixnum)
   (physical-blocks  : :fixnum)
   (kv-saved-pct     : :integer)
   (zero-leak?       : :boolean))
  id: tao3k/kontinuum#mcts-search-report
  transparent: #t
  final: #t)

(defstruct semantic-rollback-report
  ((sessions                  : :fixnum)
   (rollback-count            : :fixnum)
   (kont-tokens-computed      : :fixnum)
   (cfg-retry-tokens-computed : :fixnum)
   (tokens-saved-pct          : :integer)
   (zero-leak?                : :boolean))
  id: tao3k/kontinuum#semantic-rollback-report
  transparent: #t
  final: #t)

(defstruct nested-control-report
  ((episodes              : :fixnum)
   (completed-branches    : :fixnum)
   (budget-aborts         : :fixnum)
   (tool-suspensions      : :fixnum)
   (marks-verified?       : :boolean)
   (linear-replay-blocked? : :boolean)
   (zero-leak?            : :boolean))
  id: tao3k/kontinuum#nested-control-report
  transparent: #t
  final: #t)

(define-type ContinuationBackendSymbol
  (Or (Exactly 'native-control)
      (Exactly 'portable-control)))

(define-type OneShotStateSymbol
  (Or (Exactly 'live)
      (Exactly 'consumed)
      (Exactly 'multishot)))

(define-type (ProcedureValue @ Type.)
  .element?: procedure?)

(define-type (PromptTagValue @ Type.)
  .element?: prompt-tag?)

(define-type (EffectValue @ Type.)
  .element?: (lambda (v)
               (or (decode-effect? v)
                   (fork-effect? v)
                   (suspend-effect? v)
                   (backtrack-effect? v)
                   (rollback-checkpoint? v)
                   (number? v)
                   (pair? v)
                   (null? v)
                   (boolean? v)
                   (symbol? v)
                   (string? v))))

(define-type (BranchList @ Type.)
  .element?: list?)

(define-type (ReasonValue @ Type.)
  .element?: (lambda (v) (or (symbol? v) (pair? v) (string? v))))

(define-type (SymbolValue @ Type.)
  .element?: symbol?)

(define-type (MarkValue @ Type.)
  .element?: (lambda (v) (or (number? v) (symbol? v) (string? v) (boolean? v))))

(define-type (MarkList @ Type.)
  .element?: list?)

(define-type (OneshotGuardValue @ Type.)
  .element?: oneshot-guard?)

(define-type (MctsSearchReportValue @ Type.)
  .element?: mcts-search-report?)

(define-type (SemanticRollbackReportValue @ Type.)
  .element?: semantic-rollback-report?)

(define-type (NestedControlReportValue @ Type.)
  .element?: nested-control-report?)

(define-type ContinuationScopeType
  (.cc (Record continuation-backend-symbol: [(.cc Function. inputs: [] outputs: [ContinuationBackendSymbol])]
               reset-thunk: [(.cc Function. inputs: [ProcedureValue] outputs: [EffectValue])]
               shift-proc: [(.cc Function. inputs: [ProcedureValue] outputs: [EffectValue])]
               make-inference-prompt-tag: [(.cc Function. inputs: [SymbolValue] outputs: [PromptTagValue])]
               call-with-prompt-tag: [(.cc Function. inputs: [PromptTagValue ProcedureValue ProcedureValue] outputs: [EffectValue])]
               abort-to-prompt-tag: [(.cc Function. inputs: [PromptTagValue EffectValue] outputs: [EffectValue])]
               shift-to-prompt-tag: [(.cc Function. inputs: [PromptTagValue ProcedureValue] outputs: [EffectValue])]
               call-with-effect-barrier: [(.cc Function. inputs: [ProcedureValue] outputs: [EffectValue])]
               with-inference-mark: [(.cc Function. inputs: [SymbolValue MarkValue ProcedureValue] outputs: [EffectValue])]
               current-inference-marks: [(.cc Function. inputs: [SymbolValue] outputs: [MarkList])]
               make-linear-oneshot: [(.cc Function. inputs: [ProcedureValue] outputs: [OneshotGuardValue])]
               invoke-linear-oneshot!: [(.cc Function. inputs: [OneshotGuardValue EffectValue] outputs: [EffectValue])]
               promote-linear-oneshot!: [(.cc Function. inputs: [OneshotGuardValue] outputs: [Bool])]
               linear-oneshot-state: [(.cc Function. inputs: [OneshotGuardValue] outputs: [OneShotStateSymbol])]
               linear-oneshot-consumed?: [(.cc Function. inputs: [OneshotGuardValue] outputs: [Bool])]
               emit-token!: [(.cc Function. inputs: [(List String)] outputs: [String])]
               fork-branches!: [(.cc Function. inputs: [BranchList] outputs: [EffectValue])]
               suspend-for-tool!: [(.cc Function. inputs: [String (List String) Integer] outputs: [String])]
               backtrack!: [(.cc Function. inputs: [ReasonValue] outputs: [EffectValue])]
               run-effect-loop: [(.cc Function. inputs: [ProcedureValue ProcedureValue] outputs: [EffectValue])]
               run-mcts-cow-search: [(.cc Function. inputs: [Integer Integer] outputs: [MctsSearchReportValue])]
               run-semantic-rollback-verification: [(.cc Function. inputs: [Integer] outputs: [SemanticRollbackReportValue])]
               run-nested-prompt-composition: [(.cc Function. inputs: [Integer] outputs: [NestedControlReportValue])]
               control-sync-governor: [Object optional: #t]
               think-trap: [Object optional: #t]
               demand-ascent: [Object optional: #t]
               effect-handlers: [Object optional: #t]
               dual-slot-pipeline: [Object optional: #t]
               dag-effects: [Object optional: #t]
               certified-orchestrator: [Object optional: #t]
               layer-stream-coherency: [Object optional: #t])
       identity: 'continuation/scope
       sealed: #t))
