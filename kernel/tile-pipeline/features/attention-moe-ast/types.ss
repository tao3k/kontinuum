;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Feature scope contract for `(tile-pipeline +attention-moe-ast)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export TilePipelineAttentionMoeAstFeatureContract)

(def TilePipelineAttentionMoeAstFeatureContract
  (make-feature-scope-contract
    'tile-pipeline/attention-moe-ast-feature
    'attention-moe-ast
    'tile-pipeline-attention-moe-ast
    'tile-pipeline-flash-gqa-mla-and-sparse-moe-ast))
