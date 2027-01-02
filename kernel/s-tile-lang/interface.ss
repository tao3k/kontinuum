;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Kernel.STileLang` (`kernel/s-tile-lang/interface.ss`).
;;; Uses `(prefix-in ...)` dispatch and declarative `features:` matching `Std.Decoding`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export STileLang
        (import: "types.ss")
        (import: "objects.ss"))

(.def STileLang
  identity: 's-tile-lang
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.portable-tile-language
          kontinuum.cap.s-tile-lang-unified-abstraction
          kontinuum.cap.five-backend-lowering
          kontinuum.cap.npu-bulk-tile-five-pipe
          kontinuum.cap.verified-tile-geometry
          kontinuum.assurance.zero-vendor-token)
  core:
  (.o admissions: (.o)
      scope-contract: STileLangScopeType
      exports:
      (.o facade: impl.STileLang.
          targets: (.o metal:  impl.MetalBackend.
                       cuda:   impl.CudaBackend.
                       rocm:   impl.RocmBackend.
                       vulkan: impl.VulkanBackend.
                       ascend: impl.AscendBackend.)
          prototypes: (.o tile-lowering-base:        impl.TileLoweringBase.
                          metal-tile-lowering:       impl.MetalTileLowering.
                          cuda-tile-lowering:        impl.CudaTileLowering.
                          rocm-tile-lowering:        impl.RocmTileLowering.
                          ascend-tile-lowering:      impl.AscendTileLowering.
                          ascend-pipe-tile-lowering: impl.AscendPipeTileLowering.
                          vulkan-tile-lowering:      impl.VulkanTileLowering.
                          metal-apple-physics:       impl.MetalAppleSiliconPhysics.
                          cuda-hopper-physics:       impl.CudaHopperPhysics.
                          ascend-910b-physics:       impl.Ascend910BPhysics.)))
  features: '(metal
              cuda
              rocm
              vulkan
              ascend))
