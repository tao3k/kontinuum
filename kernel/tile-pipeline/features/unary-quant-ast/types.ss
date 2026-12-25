;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Feature scope contract for `(tile-pipeline +unary-quant-ast)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export TilePipelineUnaryQuantAstFeatureContract)

(def TilePipelineUnaryQuantAstFeatureContract
  (make-feature-scope-contract
    'tile-pipeline/unary-quant-ast-feature
    'unary-quant-ast
    'tile-pipeline-unary-quant-ast
    'tile-pipeline-sub-byte-unary-and-ternary-quant-ast))
