;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(bitplane-dma +superblock-tape-bridge)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" SuperblockTapeBridgeFeatureContract)
        (only-in "./objects.ss" EnableSuperblockTapeBridgeFeature))

(export Feature)

(.def Feature
  requires: '(bitplane-dma/wavefront-epilogue-lowering bitplane-dma/spec-tree-wave-lowering)
  implied-modules: '()
  refine: EnableSuperblockTapeBridgeFeature
  contract: SuperblockTapeBridgeFeatureContract)
