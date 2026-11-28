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
          kontinuum.cap.incremental-graph)
  core:
  (.o admissions: (.o)
      scope-contract: GraphIrScopeType
      exports:
      (.o make-transformer-decode-graph: impl.make-transformer-decode-graph
          graph-node-count: impl.graph-node-count
          graph-generation: impl.graph-generation
          graph-cold-compile!: impl.graph-cold-compile!
          graph-incremental-repair!: impl.graph-incremental-repair!
          graph-repair-report-total-nodes: impl.graph-repair-report-total-nodes
          graph-repair-report-dirty-nodes: impl.graph-repair-report-dirty-nodes
          graph-repair-report-preserved-nodes: impl.graph-repair-report-preserved-nodes
          graph-repair-report-reused-ratio-pct: impl.graph-repair-report-reused-ratio-pct
          graph-repair-report-equivalent-to-cold?: impl.graph-repair-report-equivalent-to-cold?
          benchmark-incremental-vs-cold-repair: impl.benchmark-incremental-vs-cold-repair))
  features: (.o))
