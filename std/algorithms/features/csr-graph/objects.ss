;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/csr-graph)
(export StdCsrGraphExports EnableStdCsrGraph)

(def StdCsrGraphExports
  (.o (feature := 'csr-graph-analyzer)
      (implementation := 'csr-tarjan-scc-critical-path-and-dirty-cone)
      (prototype := CsrGraphAnalyzerBase.)
      (build-dag := csr-build-dag)
      (acyclic? := csr-dag-acyclic?)
      (topo-order := csr-dag-topo-order)
      (dirty-cone := csr-dag-dirty-cone)
      (critical-path := csr-dag-critical-path)
      (tree-valid? := csr-tree-parent-array-valid?)))

(def (EnableStdCsrGraph (inherited :~ object?))
  (.o (:: self inherited)
      (csr-graph := StdCsrGraphExports)))
