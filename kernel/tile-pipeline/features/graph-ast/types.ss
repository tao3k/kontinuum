;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Feature scope contract for `(tile-pipeline +graph-ast)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export TilePipelineGraphAstFeatureContract)

(def TilePipelineGraphAstFeatureContract
  (make-feature-scope-contract
    'tile-pipeline/graph-ast-feature
    'graph-ast
    'tile-pipeline-graph-ast
    'tile-pipeline-portable-tile-lang-graph-ast-and-algebra))
