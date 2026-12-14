;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Scope Types for `runtime/oopp-prefill/` (`ADR-0097`, `REQ-EMMU-48`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type Function. Object Record String Symbol Bool List)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType)
        "./objects.ss")

(export OoppPrefillPrototypesType
        OoppPrefillContractsType
        OoppPrefillScopeType)

(define-type OoppPrefillPrototypesType
  (.cc (Record boundary-contract: [Object]
               scheduler: [Object]
               pyramid-curve: [Object]
               exfold-gpu-policy: [Object]
               priority-wave-queue: [Object]
               superwave-hetero-policy: [Object]
               epistemic-bypass-policy: [Object]
               online-exfold-centroid: [Object]
               slc-hot-affinity: [Object]
               zero-penalty-ctx-governor: [Object]
               megawave-amortization: [Object]
               serpentine-slc-schedule: [Object]
               megawave-pyramid-curve: [Object]
               tiered-vpt-precision: [Object]
               megawave-disjoint-ring: [Object]
               autonomous-cold-migration: [Object]
               decoupled-shared-dag: [Object]
               parallel-coalescer: [Object]
               zerospill-paired-tile: [Object]
               context-ceiling-governor: [Object]
               convergence-depth-skip: [Object]
               compact-activation-pipe: [Object]
               graded-k-budget: [Object]
               block-sparse-down-proj: [Object]
               active-shared-spine-pure: [Object]
               zero-penalty-ctx-ceiling-governor: [Object]
               conv-novelty-pyramid: [Object]
               shared-gate-warmup-compact: [Object]
               protected-spine-mask: [Object]
               exfold-table: [Object]
               six-law-oopp-prefill: [Object]
               scale-free-residency-governor: [Object])
       sealed: #t))

(define-type OoppPrefillContractsType
  (.cc (Record scheduler: [Type]
               chunk-plan: [Type]
               hybrid-schedule: [Type]
               six-law-oopp-decision: [Type])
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
               plan-oopp-pyramid-curve: [ProcedureType]
               oopp-effective-compute-ratio-bps: [ProcedureType]
               plan-oopp-exfold-policy: [ProcedureType]
               sort-oopp-waves-out-of-order: [ProcedureType]
               settle-oopp-stream-lease: [ProcedureType]
               plan-oopp-hetero-pingpong: [ProcedureType]
               select-epistemic-bypass-k: [ProcedureType]
               compute-adaptive-survival-bps: [ProcedureType]
               plan-zero-penalty-context-regime: [ProcedureType]
               plan-megawave-slc-dispatch: [ProcedureType]
               plan-megawave-pyramid-schedule: [ProcedureType]
               plan-tiered-vpt-ring-execution: [ProcedureType]
               plan-vpt-migration-dag: [ProcedureType]
               plan-parallel-coalesce-zerospill: [ProcedureType]
               plan-convergence-skip-compact-act: [ProcedureType]
               plan-graded-k-block-sparse: [ProcedureType]
               plan-active-shared-spine-pure: [ProcedureType]
               evaluate-zero-penalty-ctx-governor: [ProcedureType]
               plan-conv-novelty-pyramid-schedule: [ProcedureType]
               evaluate-shared-gate-warmup-policy: [ProcedureType]
               resolve-compact-bucket-energy-slot: [ProcedureType]
               six-law-evaluate-oopp-prefill: [ProcedureType]
               six-law-scale-free-residency-plan: [ProcedureType]
               six-law-compute-prefill-bpat: [ProcedureType]
               make-protected-spine-mask: [ProcedureType]
               make-exfold-table: [ProcedureType]
               verify-oopp-prefill-plan!:
                 [(.cc Function. inputs: [Object] outputs: [Bool])]
               prototypes: [OoppPrefillPrototypesType]
               contracts: [OoppPrefillContractsType])
       identity: 'oopp-prefill/scope
       sealed: #t))
