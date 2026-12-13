;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Object Bool Or Exactly Symbol List String)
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
  ((id          :  :fixnum)
   (name        :  :symbol)
   (kernel-op   :  :symbol)
   (device      :  :symbol)
   (tile-m      :  :fixnum)
   (tile-n      :  :fixnum)
   (effect-kind :  :symbol)
   (after-ids   :~ (list-of? fixnum?) :- :list)
   (cost-us     :  :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-task-node)

(defstruct tile-pipeline-ir
  ((name  :  :symbol)
   (tasks :~ (list-of? tile-task-node?) :- :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-pipeline-ir)

(defstruct tile-pipeline-analysis
  ((acyclic?                : :boolean)
   (wave-count              : :fixnum)
   (waves                   : :list)
   (overlap-pairs           : :list)
   (illegal-replays-blocked : :list)
   (sequential-cost-us      : :integer)
   (overlapped-cost-us      : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-pipeline-analysis)

(defstruct tile-pipeline-comparison-report
  ((targets-lowered-count   : :fixnum)
   (acyclic?                : :boolean)
   (overlap-pairs-count     : :fixnum)
   (illegal-replays-blocked : :fixnum)
   (sequential-cost-us      : :integer)
   (overlapped-cost-us      : :integer)
   (baseline-c11-us         : :integer)
   (unified-c11-us          : :integer)
   (measured-speedup-x100   : :integer)
   (tokens-executed         : :fixnum)
   (mask-compliant?         : :boolean)
   (zero-leak?              : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-pipeline-comparison-report)

(defstruct metal-tile-execution-report
  ((metal-available?    : :boolean)
   (device-name         : :string)
   (zero-copy-arena?    : :boolean)
   (metal-0ulp-rmsnorm? : :boolean)
   (metal-0ulp-gemm?    : :boolean)
   (metal-fast-us       : :integer)
   (metal-0ulp-us       : :integer)
   (tokens-executed     : :fixnum)
   (mask-compliant?     : :boolean)
   (zero-leak?          : :boolean))
  transparent: #t
  final: #t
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
               metal-tile-execution-report-zero-leak?: [(.cc Function. inputs: [MetalTileExecutionReportType] outputs: [Bool])]
               msl-staging: [Object optional: #t]
               tile-op-lattice: [Object optional: #t]
               unary-quant-ast: [Object optional: #t]
               decode-ssm-ast: [Object optional: #t]
               attention-moe-ast: [Object optional: #t]
               vpt-shaders: [Object optional: #t]
               graph-ast: [Object optional: #t]
               shader-bundles: [Object optional: #t])
       identity: 'tile-pipeline/scope
       sealed: #t))
