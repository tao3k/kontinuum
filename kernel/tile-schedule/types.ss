;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type Type. Function. Object Record List Symbol Bool)
        (only-in :clan/poo/number Integer)
        "./objects.ss")
(export TileTaskList
        BarrierEdgeList
        WaveAssignmentList
        TileSchedulePlanType
        TileScheduleContractsType
        SchedProgramType
        SchedCursorType
        SchedCursorOrFalseType
        SchedOpOrFalseType
        SchedCutType
        RegionFootprintRowType
        DemandWindowType
        LegalityReportType
        JointCostProfileType
        JointScheduleDecisionType
        MetalExecPlanType
        TileScheduleScopeType)

(define-type (TileTaskList @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap (lambda (t) (tile-task-valid? t)) v))))

(define-type (BarrierEdgeList @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap list? v))))

(define-type (WaveAssignmentList @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap list? v))))

(define-type TileSchedulePlanType
  (.cc (Record backend-tier: [KernelBackendTier]
               deterministic-reduction?: [DeterminismFlag]
               acyclic?: [DeterminismFlag]
               task-count: [PositiveTileCount]
               barrier-edges: [BarrierEdgeList]
               execution-waves: [WaveAssignmentList])
       sealed: #t))

(define-type TileScheduleContractsType
  (.cc (Record tile-task: [Type])
       sealed: #t))

(define-type (SchedProgramType @ Type.)
  .element?: sched-program?)

(define-type (SchedCursorType @ Type.)
  .element?: sched-cursor?)

(define-type (SchedCursorOrFalseType @ Type.)
  .element?: (lambda (v) (or (not v) (sched-cursor? v))))

(define-type (SchedOpOrFalseType @ Type.)
  .element?: (lambda (v) (or (not v) (sched-op? v))))

(define-type (SchedCutType @ Type.)
  .element?: sched-cut?)

(define-type (RegionFootprintRowType @ Type.)
  .element?: (lambda (v) (and (list? v) (= (length v) 4))))

(define-type (DemandWindowType @ Type.)
  .element?: (lambda (v) (and (vector? v) (= (vector-length v) 4))))

(define-type (LegalityReportType @ Type.)
  .element?: legality-report?)

(define-type (JointCostProfileType @ Type.)
  .element?: joint-cost-profile?)

(define-type (JointScheduleDecisionType @ Type.)
  .element?: joint-schedule-decision?)

(define-type (MetalExecPlanType @ Type.)
  .element?: metal-exec-plan?)

(define-type TileScheduleScopeType
  (.cc (Record synthesize-megakernel-schedule:
               [(.cc Function. inputs: [TileTaskList] outputs: [TileSchedulePlanType])]
               tile-task-valid?:
               [(.cc Function. inputs: [Object] outputs: [DeterminismFlag])]
               prototypes: [Object]
               contracts: [TileScheduleContractsType]
               make-canonical-clause-program:
               [(.cc Function. inputs: [] optional: [Integer] outputs: [SchedProgramType])]
               make-mixed-family-decode-program:
               [(.cc Function. inputs: [] optional: [Integer] outputs: [SchedProgramType])]
               make-speculative-tree-program:
               [(.cc Function. inputs: [] optional: [Integer] outputs: [SchedProgramType])]
               find-cursor:
               [(.cc Function. inputs: [SchedProgramType Symbol] outputs: [SchedCursorOrFalseType])]
               inspect-cursor:
               [(.cc Function. inputs: [SchedProgramType SchedCursorType] outputs: [SchedOpOrFalseType])]
               inspect-region-footprint:
               [(.cc Function. inputs: [SchedProgramType] outputs: [(List RegionFootprintRowType)])]
               inspect-cuts:
               [(.cc Function. inputs: [SchedProgramType] outputs: [(List SchedCutType)])]
               sched-fuse-region:
               [(.cc Function. inputs: [SchedProgramType SchedCursorType SchedCursorType Symbol] outputs: [SchedProgramType])]
               sched-place-cut:
               [(.cc Function. inputs: [SchedProgramType SchedCursorType Symbol Symbol] outputs: [SchedProgramType])]
               sched-set-cut-policy:
               [(.cc Function. inputs: [SchedProgramType Symbol Symbol] outputs: [SchedProgramType])]
               sched-pack-shared-prefix:
               [(.cc Function. inputs: [SchedProgramType Integer] outputs: [SchedProgramType])]
               sched-select-tile:
               [(.cc Function. inputs: [SchedProgramType SchedCursorType Integer Integer] outputs: [SchedProgramType])]
               sched-set-dispatch-width:
               [(.cc Function. inputs: [SchedProgramType Symbol] outputs: [SchedProgramType])]
               verify-schedule-legality:
               [(.cc Function. inputs: [SchedProgramType] outputs: [LegalityReportType])]
               solve-joint-schedule:
               [(.cc Function. inputs: [JointCostProfileType (List DemandWindowType)] outputs: [JointScheduleDecisionType])]
               lower-schedule-to-metal-plan:
               [(.cc Function. inputs: [SchedProgramType JointScheduleDecisionType] outputs: [MetalExecPlanType])]
               roofline-tile-engine: [Object optional: #t]
               csr-dag-analyzer: [Object optional: #t])
       identity: 'tile-schedule/scope
       sealed: #t))
