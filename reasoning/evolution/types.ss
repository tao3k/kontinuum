;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Yuanxu POO scope contract for `Reasoning.evolution` (zero C/FFI).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool String Symbol List Object)
        (only-in :clan/poo/number Integer)
        (only-in "engine.ss" evolution-engine?))

(export ReasoningEvolutionEngineType
        ReasoningEvolutionHashType
        ReasoningEvolutionScopeType)

(define-type (ReasoningEvolutionEngineType @ Type.)
  .element?: evolution-engine?)

(define-type (ReasoningEvolutionHashType @ Type.)
  .element?: hash-table?)

(define-type ReasoningEvolutionScopeType
  (.cc (Record make-live-evolution-engine:
               [(.cc Function. inputs: [Integer Integer] outputs: [ReasoningEvolutionEngineType])]
               admissible-evolution-routes:
               [(.cc Function. inputs: [Symbol Bool Bool Bool Bool Bool] outputs: [(List Symbol)])]
               evolution-engine-epoch-snapshot:
               [(.cc Function. inputs: [ReasoningEvolutionEngineType] outputs: [ReasoningEvolutionHashType])]
               evolution-engine-reset-worker!:
               [(.cc Function. inputs: [ReasoningEvolutionEngineType] outputs: [ReasoningEvolutionHashType])]
               evolution-engine-admit!:
               [(.cc Function. inputs: [ReasoningEvolutionEngineType ReasoningEvolutionHashType] outputs: [ReasoningEvolutionHashType])]
               reasoning-sync-governor: [Object optional: #t])
       identity: 'reasoning-evolution/scope
       sealed: #t))
