;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Kernel.TileLang` (`kernel/tile-lang/interface.ss`).
;;; Bindings are loaded through the single entry `:tao3k/kontinuum/kernel/tile-lang/objects`;
;;; this file only declares the POO module object (tags, scope contract, export slots).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export TileLang)

(.def TileLang
  identity: 'tile-lang
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.portable-tile-language
          kontinuum.cap.five-backend-lowering
          kontinuum.cap.verified-tile-geometry
          kontinuum.assurance.zero-vendor-token)
  core:
  (.o admissions: (.o)
      scope-contract: TileLangScopeType
      exports:
      (.o prototypes: (.o tile-lowering-base: impl.TileLoweringBase.
                          metal-tile-lowering: impl.MetalTileLowering.
                          cuda-tile-lowering: impl.CudaTileLowering.
                          rocm-tile-lowering: impl.RocmTileLowering.
                          ascend-tile-lowering: impl.AscendTileLowering.
                          vulkan-tile-lowering: impl.VulkanTileLowering.)
          functions:
          (export-impl-slots impl.
            make-affine-tile-layout
            make-coop-copy-plan
            make-mma-warp-grid
            make-register-stream-plan
            make-online-attention-plan
            make-chunk-recurrent-plan
            coop-copy-plan-num-passes
            resolve-tile-lowering
            all-tile-lowerings)))
  features: (.o))
