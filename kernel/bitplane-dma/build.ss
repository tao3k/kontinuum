;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Kernel.bitplane-dma`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("types"
        "objects"
        "interface"
        "features/super32-scatter-gather/types"
        "features/super32-scatter-gather/scatter-gather-dma"
        "features/super32-scatter-gather/objects"
        "features/super32-scatter-gather/interface"
        "features/cxl-ub-chained-dma/types"
        "features/cxl-ub-chained-dma/chained-dma"
        "features/cxl-ub-chained-dma/objects"
        "features/cxl-ub-chained-dma/interface"
        "features/vocab-centroid-epilogue/types"
        "features/vocab-centroid-epilogue/centroid-epilogue"
        "features/vocab-centroid-epilogue/objects"
        "features/vocab-centroid-epilogue/interface"
        "features/wavefront-epilogue-lowering/types"
        "features/wavefront-epilogue-lowering/wavefront-lowering"
        "features/wavefront-epilogue-lowering/objects"
        "features/wavefront-epilogue-lowering/interface"
        "features/spec-tree-wave-lowering/types"
        "features/spec-tree-wave-lowering/objects"
        "features/spec-tree-wave-lowering/interface"
        "features/superblock-tape-binding/types"
        "features/superblock-tape-binding/objects"
        "features/superblock-tape-binding/interface"
        "features/multi-layer-superblock-stitcher/types"
        "features/multi-layer-superblock-stitcher/objects"
        "features/multi-layer-superblock-stitcher/interface")))
