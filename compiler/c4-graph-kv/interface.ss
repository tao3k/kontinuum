;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export C4GraphKv)

(.def C4GraphKv
  identity: 'c4-graph-kv
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.c4-graph-kv
          kontinuum.cap.agent-core-harness)
  core:
  (.o admissions: (.o)
      scope-contract: C4GraphKvScopeType
      exports:
      (.o create-c4-ctx-graph: impl.create-c4-ctx-graph
          c4-graph-add-node!: impl.c4-graph-add-node!
          c4-graph-override-node!: impl.c4-graph-override-node!
          c4-graph-compile-view: impl.c4-graph-compile-view
          c4-graph-invalidated-nodes: impl.c4-graph-invalidated-nodes
          c4-graph-pic-eligible-nodes: impl.c4-graph-pic-eligible-nodes
          c4-graph-analyze-relations: impl.c4-graph-analyze-relations
          c4-graph-plan-transition: impl.c4-graph-plan-transition
          c4-graph-epoch-rebase!: impl.c4-graph-epoch-rebase!
          c4-sexpr->canonical-string: impl.c4-sexpr->canonical-string
          c4-render-node-wire: impl.c4-render-node-wire
          c4-view-stratum-prefixes: impl.c4-view-stratum-prefixes
          c4-optimal-rebase-threshold: impl.c4-optimal-rebase-threshold
          c4-graph-view-stats: impl.c4-graph-view-stats))
  features: (.o))
