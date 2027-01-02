;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +eagle-ast)`.

(import (only-in :clan/poo/object .o object?)
        "./eagle-draft-tiles.ss"
        "./eagle-distill-tiles.ss")

(export TilePipelineEagleAstExports
        EnableTilePipelineEagleAst
        emit-eagle-draft-tiles-ast
        emit-eagle-distill-tiles-ast)

(def TilePipelineEagleAstExports
  (.o (feature := 'tile-pipeline-eagle-ast)
      (implementation := 'tile-pipeline-portable-eagle-draft-and-distill-shader-ast)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/eagle-ast/interface)
      (emit-draft-ast := emit-eagle-draft-tiles-ast)
      (emit-distill-ast := emit-eagle-distill-tiles-ast)
      (modules := '('eagle-draft-tiles
                    'eagle-distill-tiles))))

(def (EnableTilePipelineEagleAst (inherited :~ object?))
  (.o (:: self inherited)
      (eagle-ast := TilePipelineEagleAstExports)))
