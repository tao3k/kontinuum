;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol List)
        (only-in :clan/poo/number Integer))
(export (struct-out ir-node)
        (struct-out compute-graph)
        (struct-out graph-repair-report)
        IrDialectSymbol
        DeviceCapSymbol
        SensitiveDimSymbol
        IrNodeType
        ComputeGraphType
        GraphRepairReportType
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

(define-type IrDialectSymbol
  (Or (Exactly 'kont.ir.embed)
      (Exactly 'kont.ir.norm)
      (Exactly 'kont.ir.linear)
      (Exactly 'kont.ir.rope)
      (Exactly 'kont.ir.attention)
      (Exactly 'kont.ir.ffn)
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

(define-type (IrNodeType @ Type.)
  .element?: ir-node?)

(define-type (ComputeGraphType @ Type.)
  .element?: compute-graph?)

(define-type (GraphRepairReportType @ Type.)
  .element?: graph-repair-report?)

(define-type GraphIrScopeType
  (.cc (Record make-transformer-decode-graph: [(.cc Function. inputs: [] optional: [Integer] outputs: [ComputeGraphType])]
               graph-node-count: [(.cc Function. inputs: [ComputeGraphType] outputs: [Integer])]
               graph-generation: [(.cc Function. inputs: [ComputeGraphType] outputs: [Integer])]
               graph-cold-compile!: [(.cc Function. inputs: [ComputeGraphType] outputs: [Integer])]
               graph-incremental-repair!: [(.cc Function. inputs: [ComputeGraphType SensitiveDimSymbol Integer] outputs: [GraphRepairReportType])]
               graph-repair-report-total-nodes: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Integer])]
               graph-repair-report-dirty-nodes: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Integer])]
               graph-repair-report-preserved-nodes: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Integer])]
               graph-repair-report-reused-ratio-pct: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Integer])]
               graph-repair-report-equivalent-to-cold?: [(.cc Function. inputs: [GraphRepairReportType] outputs: [Bool])]
               benchmark-incremental-vs-cold-repair: [(.cc Function. inputs: [] optional: [Integer] outputs: [GraphRepairReportType])])
       identity: 'graph-ir/scope
       sealed: #t))
