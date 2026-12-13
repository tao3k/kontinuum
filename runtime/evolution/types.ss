;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Yuanxu POO scope contract for `Runtime.evolution` (Hardware Bridge
;;; docking `Reasoning.evolution` onto live Apple Metal 0-ULP actuation +
;;; Turn-Quiescent Epoch Operator Catalog Hot-Swap).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Object Bool String Symbol Keyword List Or)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/profiles/platforms/types MachineProfileContract)
        (only-in "device-eval-bridge.ss" evolution-engine?)
        (only-in "quiescent-catalog-swap.ss"
                 quiescent-catalog-coordinator?
                 CatalogEpochSnapshotContract
                 QuiescentSwapReceiptContract
                 QuiescentCoordinatorTelemetryContract))

(export EvolutionEngineType
        EvolutionHashType
        QuiescentCatalogCoordinatorType
        SelfEvolutionScopeType)

(define-type (EvolutionEngineType @ Type.)
  .element?: evolution-engine?)

(define-type (EvolutionHashType @ Type.)
  .element?: hash-table?)

(define-type (QuiescentCatalogCoordinatorType @ Type.)
  .element?: quiescent-catalog-coordinator?)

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
               [(.cc Function. inputs: [EvolutionEngineType EvolutionHashType] outputs: [EvolutionHashType])]
               make-quiescent-catalog-coordinator:
               [(.cc Function. inputs: []
                               rest: (Or Keyword DomainValueType)
                               outputs: [QuiescentCatalogCoordinatorType])]
               quiescent-coord-active-snapshot:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType]
                               outputs: [CatalogEpochSnapshotContract])]
               quiescent-coord-active-machine:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType]
                               outputs: [MachineProfileContract])]
               quiescent-coord-quiescent?:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType]
                               outputs: [Bool])]
               quiescent-coord-open-turn!:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType]
                               outputs: [CatalogEpochSnapshotContract])]
               quiescent-coord-stage-tool!:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType Integer]
                               outputs: [Bool])]
               quiescent-coord-close-think!:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType]
                               outputs: [Bool])]
               quiescent-coord-close-turn!:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType]
                               outputs: [(Or Bool CatalogEpochSnapshotContract)])]
               with-quiescent-serving-turn:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType ProcedureType]
                               outputs: [DomainValueType])]
               quiescent-coord-stage-or-commit!:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType MachineProfileContract]
                               rest: (Or Keyword DomainValueType)
                               outputs: [QuiescentSwapReceiptContract])]
               quiescent-coord-rollback!:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType]
                               outputs: [QuiescentSwapReceiptContract])]
               quiescent-coord-telemetry:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorType]
                               outputs: [QuiescentCoordinatorTelemetryContract])]
               probationary-distiller: [Object optional: #t])
       identity: 'runtime-evolution/scope
       sealed: #t))
