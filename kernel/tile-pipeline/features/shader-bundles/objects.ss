;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +shader-bundles)`.

(import (only-in :clan/poo/object .o object?))

(export TilePipelineShaderBundlesExports
        EnableTilePipelineShaderBundles)

(def TilePipelineShaderBundlesExports
  (.o (feature := 'tile-pipeline-shader-bundles)
      (implementation := 'tile-pipeline-shader-bundle-aggregation-and-synthesis)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/interface)
      (modules := '('kernel-pipeline
         'kernel-synthesis
         'shader-bundles
         'shader-bundles-attn
         'shader-bundles-core
         'shader-bundles-mla
         'shader-bundles-quant
         'shader-bundles-unary-quant))))

(def (EnableTilePipelineShaderBundles (inherited :~ object?))
  (.o (:: self inherited)
      (shader-bundles := TilePipelineShaderBundlesExports)))
