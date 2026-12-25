;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Feature scope contract for `(tile-pipeline +tile-op-lattice)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export TilePipelineTileOpLatticeFeatureContract)

(def TilePipelineTileOpLatticeFeatureContract
  (make-feature-scope-contract
    'tile-pipeline/tile-op-lattice-feature
    'tile-op-lattice
    'tile-pipeline-tile-op-lattice
    'tile-pipeline-poo-tile-op-prototype-lattice-and-clos-dispatch))
