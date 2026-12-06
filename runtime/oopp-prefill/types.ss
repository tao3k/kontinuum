;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Scope Types for `runtime/oopp-prefill/` (`ADR-0097`, `REQ-EMMU-48`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type Function. Object Record String Symbol Bool List)
        (only-in :clan/poo/number Integer)
        "./objects.ss")

(export OoppPrefillPrototypesType
        OoppPrefillContractsType
        OoppPrefillScopeType)

(define-type OoppPrefillPrototypesType
  (.cc (Record boundary-contract: [Object]
               scheduler: [Object])
       sealed: #t))

(define-type OoppPrefillContractsType
  (.cc (Record scheduler: [Type]
               chunk-plan: [Type]
               hybrid-schedule: [Type])
       sealed: #t))

(define-type OoppPrefillScopeType
  (.cc (Record make-oopp-prefill-scheduler:
                 [(.cc Function. inputs: [] optional: [String Integer Integer List Bool]
                       outputs: [OoppPrefillSchedulerContract])]
               oopp-register-layer-kind:
                 [(.cc Function. inputs: [OoppPrefillSchedulerContract Object]
                       outputs: [OoppPrefillSchedulerContract])]
               oopp-layer-kind-count:
                 [(.cc Function. inputs: [OoppPrefillSchedulerContract] outputs: [Integer])]
               plan-oopp-chunk:
                 [(.cc Function. inputs: [Integer Symbol Integer Integer Integer Integer Integer Integer Bool]
                       outputs: [OoppChunkPlanType])]
               slice-prompt-into-oopp-chunks:
                 [(.cc Function. inputs: [OoppPrefillSchedulerContract Integer Integer]
                       optional: [Integer]
                       outputs: [(List OoppChunkPlanType)])]
               plan-oopp-hybrid-schedule:
                 [(.cc Function. inputs: [OoppPrefillSchedulerContract Integer Integer Integer]
                       outputs: [OoppHybridScheduleType])]
               verify-oopp-prefill-plan!:
                 [(.cc Function. inputs: [Object] outputs: [Bool])]
               prototypes: [OoppPrefillPrototypesType]
               contracts: [OoppPrefillContractsType])
       identity: 'oopp-prefill/scope
       sealed: #t))
