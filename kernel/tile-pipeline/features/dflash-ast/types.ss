;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Feature scope contract for `(tile-pipeline +dflash-ast)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export TilePipelineDflashAstFeatureContract)

(def TilePipelineDflashAstFeatureContract
  (make-feature-scope-contract
    'tile-pipeline/dflash-ast-feature
    'dflash-ast
    'tile-pipeline-dflash-ast
    'tile-pipeline-portable-dflash-block-diffusion-shader-ast))
