;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Kernel.bitplane-dma`
;;; (`kernel/bitplane-dma/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export BitplaneDma
        (import: "types.ss")
        (import: "objects.ss"))

(.def BitplaneDma
  identity: 'bitplane-dma
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.bitplane-scatter-gather-dma
          kontinuum.cap.sealed-256b-indirect-descriptor
          kontinuum.cap.persistent-kernel)
  core:
  (.o admissions: (.o)
      scope-contract: BitplaneDmaScopeType
      exports:
      (export-impl-slots impl.
        KernelBitplaneDmaProto.
        bitplane-dma-engine-admissible?
        bitplane-dma-supported-features
        resolve-backend-shannon-channel))
  features: '(super32-scatter-gather cxl-ub-chained-dma vocab-centroid-epilogue wavefront-epilogue-lowering spec-tree-wave-lowering superblock-tape-binding multi-layer-superblock-stitcher))
