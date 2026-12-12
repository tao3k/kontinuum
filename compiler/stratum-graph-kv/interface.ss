;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export StratumGraphKv)

(.def StratumGraphKv
  identity: 'stratum-graph-kv
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.stratum-graph-kv
          kontinuum.cap.agent-core-harness)
  core:
  (.o admissions: (.o)
      scope-contract: StratumGraphKvScopeType
      exports:
      (export-impl-slots impl.
        create-c4-ctx-graph
        c4-graph-add-node!
        c4-graph-override-node!
        c4-graph-compile-view
        c4-graph-invalidated-nodes
        c4-graph-pic-eligible-nodes
        c4-graph-analyze-relations
        c4-graph-plan-transition
        c4-graph-epoch-rebase!
        c4-sexpr->canonical-string
        c4-render-node-wire
        c4-view-stratum-prefixes
        c4-optimal-rebase-threshold
        c4-graph-view-stats))
  features: '(compiler-sync-governor))
