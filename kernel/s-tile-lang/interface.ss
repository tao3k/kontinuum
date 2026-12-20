;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Kernel.STileLang` (`kernel/s-tile-lang/interface.ss`).
;;; Converged POO export: delegates the entire abstract layer to `STileLang.`
;;; (`kernel/s-tile-lang/objects.ss`) with zero duplicate function-table boilerplate.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export STileLang)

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
          prototypes: (.o tile-lowering-base:        impl.TileLoweringBase.
                          metal-tile-lowering:       impl.MetalTileLowering.
                          cuda-tile-lowering:        impl.CudaTileLowering.
                          rocm-tile-lowering:        impl.RocmTileLowering.
                          ascend-tile-lowering:      impl.AscendTileLowering.
                          ascend-pipe-tile-lowering: impl.AscendPipeTileLowering.
                          vulkan-tile-lowering:      impl.VulkanTileLowering.
                          ascend-910b-physics:       impl.Ascend910BPhysics.)))
  features: (.o))
