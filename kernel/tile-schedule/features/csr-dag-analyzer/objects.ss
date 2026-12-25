;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-schedule +csr-dag-analyzer)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/kernel/tile-schedule/graph-dag-analyzer)

(export TileScheduleCsrDagAnalyzerExports
        EnableTileScheduleCsrDagAnalyzer)

(def TileScheduleCsrDagAnalyzerExports
  (.o (feature := 'csr-dag-analyzer)
      (implementation := 'csr-tarjan-scc-critical-path-and-dirty-cone)
      (library := 'tao3k/kontinuum/kernel/tile-schedule/features/csr-dag-analyzer/interface)
      (analyzer := CsrSccGraphAnalyzer.)
      (build-op-dependency-graph := build-op-dependency-graph)
      (analyze-profile-critical-path := analyze-profile-critical-path)
      (compute-dirty-op-cone := compute-dirty-op-cone)
      (certify-spec-tree-csr := certify-spec-tree-csr)))

(def (EnableTileScheduleCsrDagAnalyzer (inherited :~ object?))
  (.o (:: self inherited)
      (csr-dag-analyzer := TileScheduleCsrDagAnalyzerExports)))
