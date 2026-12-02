;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export GraphIr)

(.def GraphIr
  identity: 'graph-ir
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.typed-ir
          kontinuum.cap.incremental-graph
          kontinuum.cap.declarative-frontier-fusion)
  core:
  (.o admissions: (.o)
      scope-contract: GraphIrScopeType
      exports:
      (.o make-transformer-decode-graph: impl.make-transformer-decode-graph
          make-frontier-unfused-graph: impl.make-frontier-unfused-graph
          graph-node-count: impl.graph-node-count
          graph-generation: impl.graph-generation
          graph-cold-compile!: impl.graph-cold-compile!
          graph-incremental-repair!: impl.graph-incremental-repair!
          graph-fuse-frontier-ops: impl.graph-fuse-frontier-ops
          make-external-compiler-artifact: impl.make-external-compiler-artifact
          admit-external-compiler-artifact: impl.admit-external-compiler-artifact
          compile-scheme-dag: impl.compile-scheme-dag
          repair-scheme-dag: impl.repair-scheme-dag
          validate-lowered-dag: impl.validate-lowered-dag
          lowered-dag-equivalent?: impl.lowered-dag-equivalent?
          lowered-dag-digest: impl.lowered-dag-digest
          lowered-dag-flags: impl.lowered-dag-flags
          lowered-dag-generation: impl.lowered-dag-generation
          lowered-dag->alist: impl.lowered-dag->alist
          graph-repair-report-total-nodes: impl.graph-repair-report-total-nodes
          graph-repair-report-dirty-nodes: impl.graph-repair-report-dirty-nodes
          graph-repair-report-preserved-nodes: impl.graph-repair-report-preserved-nodes
          graph-repair-report-reused-ratio-pct: impl.graph-repair-report-reused-ratio-pct
          graph-repair-report-equivalent-to-cold?: impl.graph-repair-report-equivalent-to-cold?
          frontier-fusion-report-fused-graph: impl.frontier-fusion-report-fused-graph
          frontier-fusion-report-original-dispatches: impl.frontier-fusion-report-original-dispatches
          frontier-fusion-report-fused-dispatches: impl.frontier-fusion-report-fused-dispatches
          frontier-fusion-report-saved-dispatches: impl.frontier-fusion-report-saved-dispatches
          frontier-fusion-report-multi-proj-fusions: impl.frontier-fusion-report-multi-proj-fusions
          frontier-fusion-report-swiglu-fusions: impl.frontier-fusion-report-swiglu-fusions
          frontier-fusion-report-moe-fusions: impl.frontier-fusion-report-moe-fusions
          frontier-fusion-report-audit-0ulp-preserved?: impl.frontier-fusion-report-audit-0ulp-preserved?
          external-admission-result-admitted?: impl.external-admission-result-admitted?
          external-admission-result-reason: impl.external-admission-result-reason
          benchmark-incremental-vs-cold-repair: impl.benchmark-incremental-vs-cold-repair))
  features: (.o))
