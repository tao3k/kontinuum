;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +batched-tree-emmu)` (ADR-0108).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/batched-tree-emmu)

(export EmmuBatchedTreeExports
        EnableEmmuBatchedTree)

(def EmmuBatchedTreeExports
  (.o (feature := 'batched-tree-emmu)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/batched-tree-emmu/interface)
      (emmu-has-batched-tree-8q-smmla? := emmu-has-batched-tree-8q-smmla?)
      (compile-emmu-batched-tree-gqa-plan := compile-emmu-batched-tree-gqa-plan)
      (execute-emmu-batched-tree-8q-gqa-fanout! := execute-emmu-batched-tree-8q-gqa-fanout!)
      (compile-emmu-batched-tree-gdn-plan := compile-emmu-batched-tree-gdn-plan)
      (execute-emmu-batched-tree-gdn-fanout! := execute-emmu-batched-tree-gdn-fanout!)))

(def (EnableEmmuBatchedTree (inherited :~ object?))
  (.o (:: self inherited)
      (batched-tree-emmu := EmmuBatchedTreeExports)))
