;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +dflash-ast)`.

(import (only-in :clan/poo/object .o object?)
        "./dflash-block-diffusion-tiles.ss"
        "./dflash-real-ckpt-tiles.ss"
        "./dflash-fused-norm-tiles.ss")

(export TilePipelineDflashAstExports
        EnableTilePipelineDflashAst
        emit-dflash-block-diffusion-tiles-ast
        emit-dflash-real-ckpt-tiles-ast
        emit-dflash-fused-norm-tiles-ast)

(def TilePipelineDflashAstExports
  (.o (feature := 'tile-pipeline-dflash-ast)
      (implementation := 'tile-pipeline-portable-dflash-block-diffusion-shader-ast)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/interface)
      (emit-block-diffusion-ast := emit-dflash-block-diffusion-tiles-ast)
      (emit-real-ckpt-ast := emit-dflash-real-ckpt-tiles-ast)
      (emit-fused-norm-ast := emit-dflash-fused-norm-tiles-ast)
      (modules := '('dflash-block-diffusion-tiles
                    'dflash-real-ckpt-tiles
                    'dflash-fused-norm-tiles))))

(def (EnableTilePipelineDflashAst (inherited :~ object?))
  (.o (:: self inherited)
      (dflash-ast := TilePipelineDflashAstExports)))
