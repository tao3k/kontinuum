;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +decode-ssm-ast)`.

(import (only-in :clan/poo/object .o object?))

(export TilePipelineDecodeSsmAstExports
        EnableTilePipelineDecodeSsmAst)

(def TilePipelineDecodeSsmAstExports
  (.o (feature := 'tile-pipeline-decode-ssm-ast)
      (implementation := 'tile-pipeline-decode-ssm-gdn-and-spec-tree-ast)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/interface)
      (modules := '('decode-fast-ast
         'decode-stage-b-ast
         'decode-stage-bw-ast
         'fused-decode-stage-ast
         'fused-ext-ast
         'gemm-core-ast
         'half-gemm-ast
         'hybrid-ssm-ast
         'hybrid-ssm-dense-ast
         'looped-depth-ast
         'lossless-gemv-cegar-ast
         'openjev-head-ast
         'option-interact-ast
         'spec-tree-ast
         'ssm-ast
         'ssm-ast-ops
         'stratum-tile))))

(def (EnableTilePipelineDecodeSsmAst (inherited :~ object?))
  (.o (:: self inherited)
      (decode-ssm-ast := TilePipelineDecodeSsmAstExports)))
