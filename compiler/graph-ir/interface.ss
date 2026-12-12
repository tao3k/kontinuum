;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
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
      (export-impl-slots impl.
        make-transformer-decode-graph
        make-frontier-unfused-graph
        graph-node-count
        graph-generation
        graph-cold-compile!
        graph-incremental-repair!
        graph-fuse-frontier-ops
        make-external-compiler-artifact
        admit-external-compiler-artifact
        compile-scheme-dag
        repair-scheme-dag
        validate-lowered-dag
        lowered-dag-equivalent?
        lowered-dag-digest
        lowered-dag-flags
        lowered-dag-generation
        lowered-dag->alist
        graph-repair-report-total-nodes
        graph-repair-report-dirty-nodes
        graph-repair-report-preserved-nodes
        graph-repair-report-reused-ratio-pct
        graph-repair-report-equivalent-to-cold?
        frontier-fusion-report-fused-graph
        frontier-fusion-report-original-dispatches
        frontier-fusion-report-fused-dispatches
        frontier-fusion-report-saved-dispatches
        frontier-fusion-report-multi-proj-fusions
        frontier-fusion-report-swiglu-fusions
        frontier-fusion-report-moe-fusions
        frontier-fusion-report-audit-0ulp-preserved?
        external-admission-result-admitted?
        external-admission-result-reason
        benchmark-incremental-vs-cold-repair))
  features: (.o))
