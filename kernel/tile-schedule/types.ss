;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type Type. Function. Object Record List)
        "./objects.ss")
(export TileTaskList
        BarrierEdgeList
        WaveAssignmentList
        TileSchedulePlanType
        TileScheduleContractsType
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

(define-type TileScheduleScopeType
  (.cc (Record synthesize-megakernel-schedule:
               [(.cc Function. inputs: [TileTaskList] outputs: [TileSchedulePlanType])]
               tile-task-valid?:
               [(.cc Function. inputs: [Object] outputs: [DeterminismFlag])]
               prototypes: [Object]
               contracts: [TileScheduleContractsType])
       identity: 'tile-schedule/scope
       sealed: #t))
