;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Feature scope contract for `(tile-pipeline +eagle-ast)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export TilePipelineEagleAstFeatureContract)

(def TilePipelineEagleAstFeatureContract
  (make-feature-scope-contract
    'tile-pipeline/eagle-ast-feature
    'eagle-ast
    'tile-pipeline-eagle-ast
    'tile-pipeline-portable-eagle-draft-and-distill-shader-ast))
