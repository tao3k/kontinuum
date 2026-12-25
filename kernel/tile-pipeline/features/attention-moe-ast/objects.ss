;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +attention-moe-ast)`.

(import (only-in :clan/poo/object .o object?))

(export TilePipelineAttentionMoeAstExports
        EnableTilePipelineAttentionMoeAst)

(def TilePipelineAttentionMoeAstExports
  (.o (feature := 'tile-pipeline-attention-moe-ast)
      (implementation := 'tile-pipeline-flash-gqa-mla-and-sparse-moe-ast)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/interface)
      (modules := '('attn-core-ast
         'flash-gqa-ast
         'flash-gqa-wide-ast
         'lineage-gqa-ast
         'lineage-gqa-wide-ast
         'mla-amx-ast
         'mla-moe-ast
         'moe-fused-ast
         'moe-router-ast
         'hybrid-attention-ops-ast
         'grouped-moe-bundle-ast
         'grouped-moe-layer-ast))))

(def (EnableTilePipelineAttentionMoeAst (inherited :~ object?))
  (.o (:: self inherited)
      (attention-moe-ast := TilePipelineAttentionMoeAstExports)))
