;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record String List)
        (only-in :clan/poo/number Integer)
        "./objects.ss")
(export ProcedureValue
        EffectValue
        BranchList
        ReasonValue
        ContinuationScopeType)

(define-type (ProcedureValue @ Type.)
  .element?: procedure?)

(define-type (EffectValue @ Type.)
  .element?: (lambda (v)
               (or (decode-effect? v)
                   (fork-effect? v)
                   (suspend-effect? v)
                   (backtrack-effect? v))))

(define-type (BranchList @ Type.)
  .element?: list?)

(define-type (ReasonValue @ Type.)
  .element?: (lambda (v) (or (symbol? v) (pair? v) (string? v))))

(define-type ContinuationScopeType
  (.cc (Record reset-thunk: [(.cc Function. inputs: [ProcedureValue] outputs: [EffectValue])]
               shift-proc: [(.cc Function. inputs: [ProcedureValue] outputs: [EffectValue])]
               emit-token!: [(.cc Function. inputs: [(List String)] outputs: [String])]
               fork-branches!: [(.cc Function. inputs: [BranchList] outputs: [EffectValue])]
               suspend-for-tool!: [(.cc Function. inputs: [String (List String) Integer] outputs: [String])]
               backtrack!: [(.cc Function. inputs: [ReasonValue] outputs: [EffectValue])]
               run-effect-loop: [(.cc Function. inputs: [ProcedureValue ProcedureValue] outputs: [EffectValue])])
       identity: 'continuation/scope
       sealed: #t))
