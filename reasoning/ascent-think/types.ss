;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Sealed POO Contract Types for `Reasoning.ascent-think`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record List Symbol String Bool)
        "./objects.ss")

(export AscentThinkSpecType
        AscentThinkVerdictType
        AscentThinkAnyValue
        AscentThinkScopeType)

(define-type (AscentThinkSpecType @ Type.)
  .element?: ascent-think-spec?)

(define-type (AscentThinkVerdictType @ Type.)
  .element?: ascent-think-verdict?)

(define-type (AscentThinkAnyValue @ Type.)
  .element?: (lambda (_v) #t))

(define-type AscentThinkScopeType
  (.cc (Record ascent-deduce-think-state: [(.cc Function. inputs: [AscentThinkSpecType (List AscentThinkAnyValue)] optional: [Bool] outputs: [AscentThinkVerdictType])]
               ascent-decide-from-receipts: [(.cc Function. inputs: [(List AscentThinkAnyValue) (List AscentThinkAnyValue) (List AscentThinkAnyValue) (List AscentThinkAnyValue)] outputs: [Symbol])]
               ascent-think-step-with-effects!: [(.cc Function. inputs: [AscentThinkSpecType (List AscentThinkAnyValue)] optional: [Bool] outputs: [AscentThinkVerdictType])]
               ascent-extract-clause-facts: [(.cc Function. inputs: [String] outputs: [(List AscentThinkAnyValue)])]
               install-live-ascent-think-coprocessor!: [(.cc Function. inputs: [] outputs: [Bool])]
               shutdown-live-ascent-think-coprocessor!: [(.cc Function. inputs: [] outputs: [Symbol])]
               ascent-think-coprocessor-telemetry: [(.cc Function. inputs: [] outputs: [AscentThinkAnyValue])])
       identity: 'ascent-think/scope
       sealed: #t))
