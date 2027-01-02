;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +msl-staging)`.

(import (only-in :clan/poo/object .o object?))

(export TilePipelineMslStagingExports
        EnableTilePipelineMslStaging)

(def TilePipelineMslStagingExports
  (.o (feature := 'tile-pipeline-msl-staging)
      (implementation := 'tile-pipeline-homoiconic-msl-and-cross-backend-staging)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/interface)
      (modules := '('cross-backend-ast
         'cross-backend-ast-kernels
         'kernels
         'msl-staging
         'msl-staging-core
         'cps-persistent-ffn-ast
         'persistent-megakernel-q4gpu-ast
         'persistent-megakernel-vm-ast
         'super-block-annihilation-ast
         'msl-staging-fwht
         'shader-bundle-core
         'tile-algebra))))

(def (EnableTilePipelineMslStaging (inherited :~ object?))
  (.o (:: self inherited)
      (msl-staging := TilePipelineMslStagingExports)))
