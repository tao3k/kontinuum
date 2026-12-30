;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Stateless Compiler Interface for `Compiler.StratumGraphKv`.
;;; Stateful Graph-EMMU-KV lifecycle lives exclusively in `runtime/emmu-kv/`.
(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "core.ss" core.)
        (prefix-in "ascent-engine.ss" ascent.))
(export StratumGraphKv
        (import: "types.ss")
        (import: "objects.ss"))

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
      (.o sexpr->canonical-string:    core.c4-sexpr->canonical-string
          fnv1a-64-string:            core.c4-fnv1a-64-string
          render-node-wire-fields:    core.c4-render-node-wire-fields
          linearize-node-table:       core.c4-linearize-node-table
          transitive-invalidated-ids: core.c4-transitive-invalidated-ids
          pic-eligible-ids:           core.c4-pic-eligible-ids
          epoch-rebase-node-table:    core.c4-epoch-rebase-node-table
          ascent-analyze-table:       ascent.c4-ascent-analyze-table))
  features: '(compiler-sync-governor))
