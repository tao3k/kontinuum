;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Yuanxu POO scope contract for `Runtime.evolution` (zero `Any`).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool String Symbol List)
        (only-in :clan/poo/number Integer)
        (only-in "engine.ss" evolution-engine?))

(export EvolutionEngineType
        EvolutionHashType
        SelfEvolutionScopeType)

(define-type (EvolutionEngineType @ Type.)
  .element?: evolution-engine?)

(define-type (EvolutionHashType @ Type.)
  .element?: hash-table?)

(define-type SelfEvolutionScopeType
  (.cc (Record make-live-evolution-engine:
               [(.cc Function. inputs: [Integer Integer] outputs: [EvolutionEngineType])]
               admissible-evolution-routes:
               [(.cc Function. inputs: [Symbol Bool Bool Bool Bool Bool] outputs: [(List Symbol)])]
               run-isolated-metal-eval:
               [(.cc Function. inputs: [String String String Integer Integer Integer] outputs: [EvolutionHashType])]
               evolution-engine-epoch-snapshot:
               [(.cc Function. inputs: [EvolutionEngineType] outputs: [EvolutionHashType])]
               evolution-engine-reset-worker!:
               [(.cc Function. inputs: [EvolutionEngineType] outputs: [EvolutionHashType])]
               evolution-engine-admit!:
               [(.cc Function. inputs: [EvolutionEngineType EvolutionHashType] outputs: [EvolutionHashType])])
       identity: 'runtime-evolution/scope
       sealed: #t))
