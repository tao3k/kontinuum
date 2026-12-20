;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-pipeline +tile-op-lattice)`.

(import (only-in :clan/poo/object .o object?))

(export TilePipelineTileOpLatticeExports
        EnableTilePipelineTileOpLattice)

(def TilePipelineTileOpLatticeExports
  (.o (feature := 'tile-pipeline-tile-op-lattice)
      (implementation := 'tile-pipeline-poo-tile-op-prototype-lattice-and-clos-dispatch)
      (library := 'tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/interface)
      (modules := '('model-blueprint-compiler
         'paired-k-dequant-helpers
         'spec-quant-formats
         'tile-op-clos-dispatch
         'tile-op-mixins
         'tile-op-ports-and-prologue
         'tile-op-prototypes
         'npu-disaggregated-waves
         'tile-op-spec-frontend))))

(def (EnableTilePipelineTileOpLattice (inherited :~ object?))
  (.o (:: self inherited)
      (tile-op-lattice := TilePipelineTileOpLatticeExports)))
