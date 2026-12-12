;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for
;;; `+single-node-lowmem-energy-engine` (Wave-27 ADR-0217, Ceilings XVI-XVIII).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Function. Bool Exactly)
        (only-in :clan/poo/number Integer)
        "../../single-node-lowmem-energy-engine.ss")

(export LowmemEnergyFeatureRecord
        SingleNodeLowmemEnergyEngineFeatureScopeType)

(define-type LowmemEnergyFeatureRecord
  (.cc (Record feature: [(Exactly 'single-node-lowmem-energy-engine)]
               implementation: [(Exactly 'still-slab-poo-composed-ceilings-16-to-18-engine)]
               SingleNodeLowmemEnergyEngine.: [LowmemEnergyEngineContract]
               keyless-chat-state-create: [(.cc Function. inputs: []
                                                optional: [Integer Integer Integer Integer Integer Integer]
                                                outputs: [LowmemChatStateType])]
               keyless-chat-fold-turn!: [(.cc Function. inputs: [LowmemChatStateType Integer Bool Bool Integer]
                                              outputs: [Bool])]
               keyless-chat-anchor-present?: [(.cc Function. inputs: [LowmemChatStateType Integer] outputs: [Bool])]
               keyless-chat-total-ram-kib: [(.cc Function. inputs: [LowmemChatStateType] outputs: [Integer])]
               lut-quant-margin-safe?: [(.cc Function. inputs: [Integer Integer Integer] outputs: [Bool])]
               asymmetric-island-route: [(.cc Function.
                                              inputs: [Integer Integer
                                                       Integer Integer Integer Integer Integer
                                                       Integer Integer Integer Integer Integer
                                                       Integer Integer Integer Integer Integer]
                                              outputs: [Integer])]
               ub-pingpong-stage-admit?: [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [Bool])]
               tile-backend-eval: [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [Integer])]
               pingpong-stream-create: [(.cc Function. inputs: []
                                             optional: [Integer Integer Integer Integer Integer]
                                             outputs: [LowmemStreamStateType])]
               pingpong-stream-admit-write?: [(.cc Function. inputs: [LowmemStreamStateType Integer Integer] outputs: [Bool])]
               pingpong-stream-advance!: [(.cc Function. inputs: [LowmemStreamStateType Integer Integer Integer] outputs: [Bool])]
               pingpong-fused-dequant-spill-bytes: [(.cc Function. inputs: [Bool Integer] outputs: [Integer])])
       identity: 'std/algorithms/single-node-lowmem-energy-engine-feature-record
       sealed: #t))

(define-type SingleNodeLowmemEnergyEngineFeatureScopeType
  (.cc (Record single-node-lowmem-energy-engine: [LowmemEnergyFeatureRecord])
       identity: 'std/algorithms/single-node-lowmem-energy-engine-feature-scope))
