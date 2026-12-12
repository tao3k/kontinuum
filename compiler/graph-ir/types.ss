;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol List)
        (only-in :clan/poo/number Integer)
        "dag-lowerer.ss")
(export (struct-out ir-node)
        (struct-out compute-graph)
        (struct-out graph-repair-report)
        (struct-out frontier-fusion-report)
        (struct-out external-compiler-artifact)
        (struct-out external-admission-result)
        (struct-out dag-node)
        (struct-out lowered-dag)
        IrDialectSymbol
        DeviceCapSymbol
        SensitiveDimSymbol
        FrontierArchSymbol
        CompilerKindSymbol
        IrNodeType
        ComputeGraphType
        GraphRepairReportType
        FrontierFusionReportType
        ExternalCompilerArtifactType
        ExternalAdmissionResultType
        LoweredDagType
        DagOverrideListType
        GraphIrScopeType)

(defstruct ir-node
  ((id             :  :fixnum)
   (dialect        :  :symbol)
   (op-name        :  :symbol)
   (inputs         :  :list)
   (outputs        :  :list)
   (sensitive-dims :~ (list-of? symbol?) :- :list)
   (compiled-plan  :? :list)
   (version        :- :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#ir-node)

(defstruct compute-graph
  ((nodes         :~ (list-of? ir-node?) :- :list)
   (env           :- :list)
   (generation    :- :fixnum)
   (rebuild-count :- :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#compute-graph)

(defstruct graph-repair-report
  ((total-nodes         : :fixnum)
   (dirty-nodes         : :fixnum)
   (preserved-nodes     : :fixnum)
   (reused-ratio-pct    : :integer)
   (equivalent-to-cold? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#graph-repair-report)

(defstruct frontier-fusion-report
  ((fused-graph           : compute-graph)
   (backend               : :symbol)
   (batch-size            : :fixnum)
   (original-dispatches   : :fixnum)
   (fused-dispatches      : :fixnum)
   (saved-dispatches      : :fixnum)
   (multi-proj-fusions    : :fixnum)
   (swiglu-fusions        : :fixnum)
   (moe-fusions           : :fixnum)
   (audit-0ulp-preserved? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#frontier-fusion-report)

(defstruct external-compiler-artifact
  ((artifact-id                   : :symbol)
   (compiler-kind                 : :symbol)
   (target-backend                : :symbol)
   (c-abi-symbol                  : :symbol)
   (fast-math-enabled?            : :boolean)
   (has-0ulp-receipt?             : :boolean)
   (crosses-continuation-boundary? : :boolean)
   (touches-cow-refcount?         : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#external-compiler-artifact)

(defstruct external-admission-result
  ((artifact-id : :symbol)
   (admitted?   : :boolean)
   (reason      : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#external-admission-result)

(define-type IrDialectSymbol
  (Or (Exactly 'kont.ir.embed)
      (Exactly 'kont.ir.norm)
      (Exactly 'kont.ir.linear)
      (Exactly 'kont.ir.rope)
      (Exactly 'kont.ir.attention)
      (Exactly 'kont.ir.ssm)
      (Exactly 'kont.ir.ffn)
      (Exactly 'kont.ir.moe)
      (Exactly 'kont.ir.fused)
      (Exactly 'kont.ir.mask)))

(define-type DeviceCapSymbol
  (Or (Exactly 'cpu-c11)
      (Exactly 'apple-amx)
      (Exactly 'apple-metal)
      (Exactly 'cuda-sm90)))

(define-type SensitiveDimSymbol
  (Or (Exactly 'batch-size)
      (Exactly 'dtype)
      (Exactly 'kv-tier)
      (Exactly 'deterministic-mode)
      (Exactly 'vocab-size)
      (Exactly 'device-cap)))

(define-type FrontierArchSymbol
  (Or (Exactly 'gqa-dense)
      (Exactly 'mla-moe)
      (Exactly 'hybrid-ssm-moe)
      (Exactly 'looped-qwen35-ptq1)))

(define-type CompilerKindSymbol
  (Or (Exactly 'offline-mlir)
      (Exactly 'sonicboom-mlir)
      (Exactly 'cute-dsl)
      (Exactly 'native-c11)))

(define-type (IrNodeType @ Type.)
  .element?: ir-node?)

(define-type (ComputeGraphType @ Type.)
  .element?: compute-graph?)

(define-type (GraphRepairReportType @ Type.)
  .element?: graph-repair-report?)

(define-type (FrontierFusionReportType @ Type.)
  .element?: frontier-fusion-report?)

(define-type (ExternalCompilerArtifactType @ Type.)
  .element?: external-compiler-artifact?)

(define-type (ExternalAdmissionResultType @ Type.)
  .element?: external-admission-result?)

(define-type (LoweredDagType @ Type.)
  .element?: lowered-dag?)

(define-type (DagOverrideListType @ Type.)
  .element?: list?)

(define-type GraphIrScopeType
  (.cc (Record make-transformer-decode-graph: [(.cc Function. inputs: [] optional: [Integer] outputs: [ComputeGraphType])]
               make-frontier-unfused-graph: [(.cc Function. inputs: [] optional: [FrontierArchSymbol Integer] outputs: [ComputeGraphType])]
               graph-node-count: [(.cc Function. inputs: [ComputeGraphType] outputs: [Integer])]
               graph-generation: [(.cc Function. inputs: [ComputeGraphType] outputs: [Integer])]
               graph-cold-compile!: [(.cc Function. inputs: [ComputeGraphType] outputs: [Integer])]
               graph-incremental-repair!: [(.cc Function. inputs: [ComputeGraphType SensitiveDimSymbol Integer] outputs: [GraphRepairReportType])]
               graph-fuse-frontier-ops: [(.cc Function. inputs: [ComputeGraphType] optional: [DeviceCapSymbol Integer Bool] outputs: [FrontierFusionReportType])]
               make-external-compiler-artifact: [(.cc Function. inputs: [Symbol CompilerKindSymbol DeviceCapSymbol Symbol Bool Bool Bool Bool] outputs: [ExternalCompilerArtifactType])]
               admit-external-compiler-artifact: [(.cc Function. inputs: [ExternalCompilerArtifactType DeviceCapSymbol Bool] outputs: [ExternalAdmissionResultType])]
               compile-scheme-dag: [(.cc Function. inputs: [DeviceCapSymbol] optional: [Bool Integer Integer Symbol Symbol Integer Bool DagOverrideListType] outputs: [LoweredDagType])]
               repair-scheme-dag: [(.cc Function. inputs: [LoweredDagType] optional: [Symbol Integer Bool Integer Bool DagOverrideListType] outputs: [LoweredDagType])]
               validate-lowered-dag: [(.cc Function. inputs: [LoweredDagType Bool] outputs: [Symbol])]
               lowered-dag-equivalent?: [(.cc Function. inputs: [LoweredDagType LoweredDagType] outputs: [Bool])]
               lowered-dag-digest: [(.cc Function. inputs: [LoweredDagType] outputs: [Integer])]
               lowered-dag-flags: [(.cc Function. inputs: [LoweredDagType] outputs: [Integer])]
               lowered-dag-generation: [(.cc Function. inputs: [LoweredDagType] outputs: [Integer])]
               lowered-dag->alist: [(.cc Function. inputs: [LoweredDagType] outputs: [DagOverrideListType])]
               graph-repair-report-total-nodes: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Integer])]
               graph-repair-report-dirty-nodes: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Integer])]
               graph-repair-report-preserved-nodes: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Integer])]
               graph-repair-report-reused-ratio-pct: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Integer])]
               graph-repair-report-equivalent-to-cold?: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Bool])]
               frontier-fusion-report-fused-graph: [(.cc Function. inputs: [FrontierFusionReportType] outputs: [ComputeGraphType])]
               frontier-fusion-report-original-dispatches: [(.cc Function. inputs: [FrontierFusionReportType] outputs: [Integer])]
               frontier-fusion-report-fused-dispatches: [(.cc Function. inputs: [FrontierFusionReportType] outputs: [Integer])]
               frontier-fusion-report-saved-dispatches: [(.cc Function. inputs: [FrontierFusionReportType] outputs: [Integer])]
               frontier-fusion-report-multi-proj-fusions: [(.cc Function. inputs: [FrontierFusionReportType] outputs: [Integer])]
               frontier-fusion-report-swiglu-fusions: [(.cc Function. inputs: [FrontierFusionReportType] outputs: [Integer])]
               frontier-fusion-report-moe-fusions: [(.cc Function. inputs: [FrontierFusionReportType] outputs: [Integer])]
               frontier-fusion-report-audit-0ulp-preserved?: [(.cc Function. inputs: [FrontierFusionReportType] outputs: [Bool])]
               external-admission-result-admitted?: [(.cc Function. inputs: [ExternalAdmissionResultType] outputs: [Bool])]
               external-admission-result-reason: [(.cc Function. inputs: [ExternalAdmissionResultType] outputs: [Symbol])]
               benchmark-incremental-vs-cold-repair: [(.cc Function. inputs: [] optional: [Integer] outputs: [GraphRepairReportType])])
       identity: 'graph-ir/scope
       sealed: #t))
