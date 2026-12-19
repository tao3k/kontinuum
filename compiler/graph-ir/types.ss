;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc force-object)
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
        ir-dialect-symbol?
        device-cap-symbol?
        sensitive-dim-symbol?
        frontier-arch-symbol?
        compiler-kind-symbol?
        ir-node-valid?
        compute-graph-valid?
        compute-graph-node-index
        graph-repair-report-valid?
        frontier-fusion-report-valid?
        external-compiler-artifact-valid?
        external-admission-result-valid?
        dag-override-alist-valid?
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

;; ── O(1) Eq-Hash Closed Domain Tables (Zero Linear Scans) ────────────────────
(def (%make-eq-symbol-set syms)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) syms)
    ht))

(def +ir-dialect-set+
  (%make-eq-symbol-set
    '(kont.ir.embed kont.ir.norm kont.ir.linear kont.ir.rope kont.ir.attention
      kont.ir.ssm kont.ir.ffn kont.ir.moe kont.ir.fused kont.ir.mask)))

(def +device-cap-set+
  (%make-eq-symbol-set '(cpu-c11 apple-amx apple-metal cuda-sm90)))

(def +sensitive-dim-set+
  (%make-eq-symbol-set
    '(batch-size dtype kv-tier deterministic-mode vocab-size device-cap)))

(def +frontier-arch-set+
  (%make-eq-symbol-set '(gqa-dense mla-moe hybrid-ssm-moe looped-qwen35-ptq1)))

(def +compiler-kind-set+
  (%make-eq-symbol-set '(offline-mlir sonicboom-mlir cute-dsl native-c11)))

(def (%non-empty-symbol? x) => :boolean
  (if (and (symbol? x) (fx> (string-length (symbol->string x)) 0)) #t #f))

(def (ir-dialect-symbol? x) => :boolean
  (if (and (symbol? x) (hash-get +ir-dialect-set+ x)) #t #f))

(def (device-cap-symbol? x) => :boolean
  (if (and (symbol? x) (hash-get +device-cap-set+ x)) #t #f))

(def (sensitive-dim-symbol? x) => :boolean
  (if (and (symbol? x) (hash-get +sensitive-dim-set+ x)) #t #f))

(def (frontier-arch-symbol? x) => :boolean
  (if (and (symbol? x) (hash-get +frontier-arch-set+ x)) #t #f))

(def (compiler-kind-symbol? x) => :boolean
  (if (and (symbol? x) (hash-get +compiler-kind-set+ x)) #t #f))

(def (%all-sensitive-dims-valid? xs) => :boolean
  (if (and (list? xs)
           (let lp ((rest xs))
             (cond ((null? rest) #t)
                   ((sensitive-dim-symbol? (car rest)) (lp (cdr rest)))
                   (else #f))))
    #t
    #f))

(def (dag-override-alist-valid? xs) => :boolean
  (if (and (list? xs)
           (let ((seen (make-hash-table-eq)))
             (let lp ((rest xs))
               (cond ((null? rest) #t)
                     ((and (pair? (car rest))
                           (%non-empty-symbol? (caar rest))
                           (not (hash-get seen (caar rest))))
                      (hash-put! seen (caar rest) #t)
                      (lp (cdr rest)))
                     (else #f)))))
    #t
    #f))

(def (ir-node-valid? n) => :boolean
  (if (and (ir-node? n)
           (let ((id   (ir-node-id n))
                 (dial (ir-node-dialect n))
                 (op   (ir-node-op-name n))
                 (ins  (ir-node-inputs n))
                 (outs (ir-node-outputs n))
                 (sdim (ir-node-sensitive-dims n))
                 (plan (ir-node-compiled-plan n))
                 (ver  (ir-node-version n)))
             (and (fixnum? id) (fx>= id 0)
                  (ir-dialect-symbol? dial)
                  (%non-empty-symbol? op)
                  (list? ins)
                  (list? outs)
                  (%all-sensitive-dims-valid? sdim)
                  (or (not plan) (list? plan))
                  (fixnum? ver) (fx>= ver 0))))
    #t
    #f))

;; Single-pass O(N) graph node indexer (also rejects duplicate node IDs & invalid nodes).
(def (compute-graph-node-index g)
  (and (compute-graph? g)
       (let ((nodes (compute-graph-nodes g))
             (idx   (make-hash-table-eq)))
         (and (list? nodes)
              (let lp ((rest nodes))
                (cond ((null? rest) idx)
                      ((ir-node-valid? (car rest))
                       (let* ((nd (car rest))
                              (id (ir-node-id nd)))
                         (if (hash-get idx id)
                           #f
                           (begin
                             (hash-put! idx id nd)
                             (lp (cdr rest))))))
                      (else #f)))))))

(def (compute-graph-valid? g) => :boolean
  (if (and (compute-graph? g)
           (let ((env (compute-graph-env g))
                 (gen (compute-graph-generation g))
                 (reb (compute-graph-rebuild-count g)))
             (and (dag-override-alist-valid? env)
                  (fixnum? gen) (fx>= gen 0)
                  (fixnum? reb) (fx>= reb 0)
                  (if (compute-graph-node-index g) #t #f))))
    #t
    #f))

(def (graph-repair-report-valid? r) => :boolean
  (if (and (graph-repair-report? r)
           (let ((tot  (graph-repair-report-total-nodes r))
                 (dir  (graph-repair-report-dirty-nodes r))
                 (pres (graph-repair-report-preserved-nodes r))
                 (pct  (graph-repair-report-reused-ratio-pct r))
                 (eqv  (graph-repair-report-equivalent-to-cold? r)))
             (and (fixnum? tot) (fx>= tot 0)
                  (fixnum? dir) (fx>= dir 0)
                  (fixnum? pres) (fx>= pres 0)
                  (fx= tot (fx+ dir pres))
                  (exact-integer? pct) (>= pct 0) (<= pct 100)
                  (boolean? eqv))))
    #t
    #f))

(def (frontier-fusion-report-valid? r) => :boolean
  (if (and (frontier-fusion-report? r)
           (let ((fg   (frontier-fusion-report-fused-graph r))
                 (bk   (frontier-fusion-report-backend r))
                 (bs   (frontier-fusion-report-batch-size r))
                 (orig (frontier-fusion-report-original-dispatches r))
                 (fusd (frontier-fusion-report-fused-dispatches r))
                 (savd (frontier-fusion-report-saved-dispatches r))
                 (mp   (frontier-fusion-report-multi-proj-fusions r))
                 (sw   (frontier-fusion-report-swiglu-fusions r))
                 (moe  (frontier-fusion-report-moe-fusions r))
                 (zulp (frontier-fusion-report-audit-0ulp-preserved? r)))
             (and (compute-graph-valid? fg)
                  (device-cap-symbol? bk)
                  (fixnum? bs) (fx> bs 0)
                  (fixnum? orig) (fx>= orig 0)
                  (fixnum? fusd) (fx>= fusd 0)
                  (fx<= fusd orig)
                  (fixnum? savd) (fx= savd (fx- orig fusd))
                  (fixnum? mp) (fx>= mp 0)
                  (fixnum? sw) (fx>= sw 0)
                  (fixnum? moe) (fx>= moe 0)
                  (boolean? zulp))))
    #t
    #f))

(def (external-compiler-artifact-valid? a) => :boolean
  (if (and (external-compiler-artifact? a)
           (let ((aid  (external-compiler-artifact-artifact-id a))
                 (ck   (external-compiler-artifact-compiler-kind a))
                 (tb   (external-compiler-artifact-target-backend a))
                 (abi  (external-compiler-artifact-c-abi-symbol a))
                 (fm   (external-compiler-artifact-fast-math-enabled? a))
                 (zulp (external-compiler-artifact-has-0ulp-receipt? a))
                 (cc   (external-compiler-artifact-crosses-continuation-boundary? a))
                 (cow  (external-compiler-artifact-touches-cow-refcount? a)))
             (and (symbol? aid)
                  (compiler-kind-symbol? ck)
                  (device-cap-symbol? tb)
                  (%non-empty-symbol? abi)
                  (boolean? fm)
                  (boolean? zulp)
                  (boolean? cc)
                  (boolean? cow))))
    #t
    #f))

(def (external-admission-result-valid? res) => :boolean
  (if (and (external-admission-result? res)
           (let ((aid (external-admission-result-artifact-id res))
                 (adm (external-admission-result-admitted? res))
                 (rsn (external-admission-result-reason res)))
             (and (symbol? aid)
                  (boolean? adm)
                  (%non-empty-symbol? rsn)
                  (if adm
                    (and (%non-empty-symbol? aid)
                         (eq? rsn 'admitted-c-abi-layer4))
                    (not (eq? rsn 'admitted-c-abi-layer4))))))
    #t
    #f))

(define-type (IrDialectSymbol @ Type.)
  identity: 'graph-ir/dialect-symbol
  .element?: ir-dialect-symbol?)

(define-type (DeviceCapSymbol @ Type.)
  identity: 'graph-ir/device-cap-symbol
  .element?: device-cap-symbol?)

(define-type (SensitiveDimSymbol @ Type.)
  identity: 'graph-ir/sensitive-dim-symbol
  .element?: sensitive-dim-symbol?)

(define-type (FrontierArchSymbol @ Type.)
  identity: 'graph-ir/frontier-arch-symbol
  .element?: frontier-arch-symbol?)

(define-type (CompilerKindSymbol @ Type.)
  identity: 'graph-ir/compiler-kind-symbol
  .element?: compiler-kind-symbol?)

(define-type (IrNodeType @ Type.)
  identity: 'graph-ir/ir-node
  .element?: ir-node-valid?)

(define-type (ComputeGraphType @ Type.)
  identity: 'graph-ir/compute-graph
  .element?: compute-graph-valid?)

(define-type (GraphRepairReportType @ Type.)
  identity: 'graph-ir/graph-repair-report
  .element?: graph-repair-report-valid?)

(define-type (FrontierFusionReportType @ Type.)
  identity: 'graph-ir/frontier-fusion-report
  .element?: frontier-fusion-report-valid?)

(define-type (ExternalCompilerArtifactType @ Type.)
  identity: 'graph-ir/external-compiler-artifact
  .element?: external-compiler-artifact-valid?)

(define-type (ExternalAdmissionResultType @ Type.)
  identity: 'graph-ir/external-admission-result
  .element?: external-admission-result-valid?)

(define-type (LoweredDagType @ Type.)
  identity: 'graph-ir/lowered-dag
  .element?: lowered-dag?)

(define-type (DagOverrideListType @ Type.)
  identity: 'graph-ir/dag-override-alist
  .element?: dag-override-alist-valid?)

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

(for-each force-object
          (list IrDialectSymbol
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
                GraphIrScopeType))
