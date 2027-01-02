;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +vpt-shaders)`.

(import (only-in :clan/poo/object .o object?))

(export TilePipelineVptShadersExports
        EnableTilePipelineVptShaders)

(def TilePipelineVptShadersExports
  (.o (feature := 'tile-pipeline-vpt-shaders)
      (implementation := 'tile-pipeline-vpt-megawave-shader-family)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/interface)
      (modules := '('amx-large-and-group-coalesce
         'amx-medium-tiles
         'amx-narrow-and-par-bucket
         'amx-small-and-mixed
         'amx-ultra-wide-down-and-gram
         'amx-ultra-wide-gate-up
         'block-accum-float-helpers
         'block-accum-half-helpers
         'canonical-reduce
         'coalesced-down-and-quant
         'compact-gemv-amx-and-graded-hist
         'epistemic-attn-and-pyramid
         'epistemic-router-and-ema
         'exfold-scatter-and-paired-gu
         'fwht-attn-lmhead-and-norm
         'gdn-chunked-and-amx-mid
         'gdn-sweep-and-fused-router
         'gemv-small-and-bucketed
         'rmsnorm-and-shared-wide
         'router-dynk-and-flash-attn
         'router-softmax-and-wide-amx
         'shader-bundles-vpt
         'shared-expert-base
         'shared-multitile-and-hist
         'shuffle-amx-and-router-logits
         'spine-emit-and-active-shared
         'zerospill-compact-and-gate-conv
         'zerospill-energy-and-active-hist
         'zerospill-paired-down-and-shared
         'zerospill-sparse-and-fused-ffn))))

(def (EnableTilePipelineVptShaders (inherited :~ object?))
  (.o (:: self inherited)
      (vpt-shaders := TilePipelineVptShadersExports)))
