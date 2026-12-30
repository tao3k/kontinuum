;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(bitplane-dma +multi-layer-superblock-stitcher)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss" "./objects.ss"))

(.def Feature
  requires: '(bitplane-dma/superblock-tape-binding)
  implied-modules: '()
  refine: EnableMultiLayerSuperblockStitcherFeature
  contract: MultiLayerSuperblockStitcherFeatureContract)
