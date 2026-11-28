;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol List String)
        (only-in :clan/poo/number Integer))
(export (struct-out tile-task-node)
        (struct-out tile-pipeline-ir)
        (struct-out tile-pipeline-analysis)
        (struct-out tile-pipeline-comparison-report)
        (struct-out metal-tile-execution-report)
        TileDeviceSymbol
        TileEffectKindSymbol
        TileTargetSymbol
        TileTaskNodeType
        TilePipelineIrType
        TilePipelineAnalysisType
        TilePipelineComparisonReportType
        MetalTileExecutionReportType
        TilePipelineScopeType)

(defstruct tile-task-node
  (id
   name
   kernel-op
   device
   tile-m
   tile-n
   effect-kind
   after-ids
   cost-us)
  transparent: #t
  id: tao3k/kontinuum#tile-task-node)

(defstruct tile-pipeline-ir
  (name
   tasks)
  transparent: #t
  id: tao3k/kontinuum#tile-pipeline-ir)

(defstruct tile-pipeline-analysis
  (acyclic?
   wave-count
   waves
   overlap-pairs
   illegal-replays-blocked
   sequential-cost-us
   overlapped-cost-us)
  transparent: #t
  id: tao3k/kontinuum#tile-pipeline-analysis)

(defstruct tile-pipeline-comparison-report
  (targets-lowered-count
   acyclic?
   overlap-pairs-count
   illegal-replays-blocked
   sequential-cost-us
   overlapped-cost-us
   baseline-c11-us
   unified-c11-us
   measured-speedup-x100
   tokens-executed
   mask-compliant?
   zero-leak?)
  transparent: #t
  id: tao3k/kontinuum#tile-pipeline-comparison-report)

(defstruct metal-tile-execution-report
  (metal-available?
   device-name
   zero-copy-arena?
   metal-0ulp-rmsnorm?
   metal-0ulp-gemm?
   metal-fast-us
   metal-0ulp-us
   tokens-executed
   mask-compliant?
   zero-leak?)
  transparent: #t
  id: tao3k/kontinuum#metal-tile-execution-report)

(define-type TileDeviceSymbol
  (Or (Exactly 'gpu0)
      (Exactly 'gpu1)
      (Exactly 'link0)
      (Exactly 'amx0)))

(define-type TileEffectKindSymbol
  (Or (Exactly 'pure-cow-multishot)
      (Exactly 'linear-one-shot)))

(define-type TileTargetSymbol
  (Or (Exactly 'apple-amx)
      (Exactly 'apple-metal)
      (Exactly 'cuda-sm90)))

(define-type (TileTaskNodeType @ Type.)
  .element?: tile-task-node?)

(define-type (TilePipelineIrType @ Type.)
  .element?: tile-pipeline-ir?)

(define-type (TilePipelineAnalysisType @ Type.)
  .element?: tile-pipeline-analysis?)

(define-type (TilePipelineComparisonReportType @ Type.)
  .element?: tile-pipeline-comparison-report?)

(define-type (MetalTileExecutionReportType @ Type.)
  .element?: metal-tile-execution-report?)

(define-type TilePipelineScopeType
  (.cc (Record make-canonical-decode-pipeline: [(.cc Function. inputs: [] outputs: [TilePipelineIrType])]
               lower-pipeline-for-target: [(.cc Function. inputs: [TilePipelineIrType TileTargetSymbol] outputs: [(List Symbol)])]
               analyze-tile-pipeline: [(.cc Function. inputs: [TilePipelineIrType (List Integer)] outputs: [TilePipelineAnalysisType])]
               run-tile-pipeline-comparison: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [TilePipelineComparisonReportType])]
               run-metal-tile-pipeline-execution: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [MetalTileExecutionReportType])]
               tile-pipeline-analysis-acyclic?: [(.cc Function. inputs: [TilePipelineAnalysisType] outputs: [Bool])]
               tile-pipeline-analysis-wave-count: [(.cc Function. inputs: [TilePipelineAnalysisType] outputs: [Integer])]
               tile-pipeline-analysis-overlap-pairs: [(.cc Function. inputs: [TilePipelineAnalysisType] outputs: [(List (List Integer))])]
               tile-pipeline-analysis-illegal-replays-blocked: [(.cc Function. inputs: [TilePipelineAnalysisType] outputs: [(List Integer)])]
               tile-pipeline-comparison-report-targets-lowered-count: [(.cc Function. inputs: [TilePipelineComparisonReportType] outputs: [Integer])]
               tile-pipeline-comparison-report-acyclic?: [(.cc Function. inputs: [TilePipelineComparisonReportType] outputs: [Bool])]
               tile-pipeline-comparison-report-overlap-pairs-count: [(.cc Function. inputs: [TilePipelineComparisonReportType] outputs: [Integer])]
               tile-pipeline-comparison-report-illegal-replays-blocked: [(.cc Function. inputs: [TilePipelineComparisonReportType] outputs: [Integer])]
               tile-pipeline-comparison-report-measured-speedup-x100: [(.cc Function. inputs: [TilePipelineComparisonReportType] outputs: [Integer])]
               tile-pipeline-comparison-report-tokens-executed: [(.cc Function. inputs: [TilePipelineComparisonReportType] outputs: [Integer])]
               tile-pipeline-comparison-report-mask-compliant?: [(.cc Function. inputs: [TilePipelineComparisonReportType] outputs: [Bool])]
               tile-pipeline-comparison-report-zero-leak?: [(.cc Function. inputs: [TilePipelineComparisonReportType] outputs: [Bool])]
               metal-tile-execution-report-metal-available?: [(.cc Function. inputs: [MetalTileExecutionReportType] outputs: [Bool])]
               metal-tile-execution-report-device-name: [(.cc Function. inputs: [MetalTileExecutionReportType] outputs: [String])]
               metal-tile-execution-report-zero-copy-arena?: [(.cc Function. inputs: [MetalTileExecutionReportType] outputs: [Bool])]
               metal-tile-execution-report-metal-0ulp-rmsnorm?: [(.cc Function. inputs: [MetalTileExecutionReportType] outputs: [Bool])]
               metal-tile-execution-report-metal-0ulp-gemm?: [(.cc Function. inputs: [MetalTileExecutionReportType] outputs: [Bool])]
               metal-tile-execution-report-tokens-executed: [(.cc Function. inputs: [MetalTileExecutionReportType] outputs: [Integer])]
               metal-tile-execution-report-mask-compliant?: [(.cc Function. inputs: [MetalTileExecutionReportType] outputs: [Bool])]
               metal-tile-execution-report-zero-leak?: [(.cc Function. inputs: [MetalTileExecutionReportType] outputs: [Bool])])
       identity: 'tile-pipeline/scope
       sealed: #t))
