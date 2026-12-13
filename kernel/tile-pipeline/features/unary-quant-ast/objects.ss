;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +unary-quant-ast)`.

(import (only-in :clan/poo/object .o object?))

(export TilePipelineUnaryQuantAstExports
        EnableTilePipelineUnaryQuantAst)

(def TilePipelineUnaryQuantAstExports
  (.o (feature := 'tile-pipeline-unary-quant-ast)
      (implementation := 'tile-pipeline-sub-byte-unary-and-ternary-quant-ast)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/interface)
      (modules := '('dequant-traits-ast
         'quant-ext-ast
         'ternary-quant-core-amx-ast
         'ternary-quant-core-ast
         'ternary-quant-tile-ast
         'unary-quant-alg-ast
         'unary-quant-amx-ast
         'unary-quant-amx-wide-k-ast
         'unary-quant-fast-ast
         'unary-quant-pretrans-ast
         'unary-quant-roofline-ast
         'unary-quant-single-batch-fast-ast
         'unary-quant-strict-ast))))

(def (EnableTilePipelineUnaryQuantAst (inherited :~ object?))
  (.o (:: self inherited)
      (unary-quant-ast := TilePipelineUnaryQuantAstExports)))
