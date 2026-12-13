;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Feature scope contract for `(tile-pipeline +vpt-shaders)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export TilePipelineVptShadersFeatureContract)

(def TilePipelineVptShadersFeatureContract
  (make-feature-scope-contract
    'tile-pipeline/vpt-shaders-feature
    'vpt-shaders
    'tile-pipeline-vpt-shaders
    'tile-pipeline-vpt-megawave-shader-family))
