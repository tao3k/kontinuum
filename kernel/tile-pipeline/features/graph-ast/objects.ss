;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +graph-ast)`.

(import (only-in :clan/poo/object .o object?))

(export TilePipelineGraphAstExports
        EnableTilePipelineGraphAst)

(def TilePipelineGraphAstExports
  (.o (feature := 'tile-pipeline-graph-ast)
      (implementation := 'tile-pipeline-portable-tile-lang-graph-ast-and-algebra)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/interface)
      (modules := '('base-gemv
         'base-hc-ssm
         'base-reduce-and-mtp-ops
         'base-transformer-ops
         'batch-embed-attn
         'batch-mv-wide
         'batch-qmm-glu-router
         'batch-router-select
         'cegar-surgical-tiles
         'coalesced-lmhead-mma-tiles
         'compact-amx-tiles
         'compact-hc-amx-tiles
         'compact-moe-amx-tiles
         'eagle-distill-tiles
         'eagle-draft-tiles
         'epistemic-super-attn-tiles
         'exact-lmhead-pruning-tiles
         'gpu-native-quant-tiles
         'graph-amx-algebra
         'graph-base-ops
         'graph-base-quant
         'graph-batch-algebra
         'graph-hc-ssm-algebra
         'graph-moe-algebra
         'graph-pipeline-objects
         'grouped-verify-attn-tiles
         'hc-ssm-gdn-ser
         'hc-ssm-gdn-wy
         'hc-ssm-pre
         'mimo-dark-slot-tiles
         'moe-amx-and-lmhead
         'moe-buckets-and-small
         'moe-gdn-decode-tiles
         'moe-lookahead-confinement-tiles
         'moe-router-mass-tiles
         'narrow-quant-decode-tiles
         'oopp-pyramid-conv-tiles
         'ordered-spine-fused-quant-tiles
         'paired-k-amx-tiles
         'paired-k-verify-tiles
         'ptq-tglut-tiles
         'quant-dequant
         'spec-quant-tiles
         'superstage-norm-merge-tiles
         'sxhalf-quant-formats
         'sxhalf-quant-tiles
         'zero-shift-hoisted-tiles))))

(def (EnableTilePipelineGraphAst (inherited :~ object?))
  (.o (:: self inherited)
      (graph-ast := TilePipelineGraphAstExports)))
