;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Yuanxu Build role for `Kernel.STileLang` (`kernel/s-tile-lang`).
;;; Organizes all 5 hardware backends as native Yuanxu features under `features/{metal,cuda,rocm,vulkan,ascend}/`
;;; with zero legacy flat re-export shims.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("receipt-base"
        "target-physics-base"
        "features/ascend/memory"
        "lowering-base"
        "target-backend-base"
        "features/metal/lowering"
        "features/metal/physics"
        "features/metal/types"
        "features/metal/objects"
        "features/metal/interface"
        "features/cuda/lowering"
        "features/cuda/physics"
        "features/cuda/types"
        "features/cuda/objects"
        "features/cuda/interface"
        "features/rocm/lowering"
        "features/rocm/physics"
        "features/rocm/types"
        "features/rocm/objects"
        "features/rocm/interface"
        "features/vulkan/lowering"
        "features/vulkan/physics"
        "features/vulkan/types"
        "features/vulkan/objects"
        "features/vulkan/interface"
        "features/ascend/lowering-simt"
        "features/ascend/lowering-pipe"
        "features/ascend/physics"
        "lowering"
        "target-physics"
        "syntax"
        "geometry-layout"
        "geometry-mma"
        "geometry-plans"
        "geometry"
        "contract"
        "pipe-loop"
        "pipe-dag"
        "pipe-gantt"
        "features/ascend/shadow-firewall"
        "pipe-session"
        "sram-lifetime"
        "tail-split"
        "features/ascend/pareto"
        "features/ascend/types"
        "features/ascend/objects"
        "features/ascend/interface"
        "algebra"
        "dispatch-mop"
        "dispatch-mop-ssm"
        "superwave-ssm"
        "superwave-mla-moe"
        "wave-compiler"
        "layer-wave-graph"
        "types"
        "objects"
        "interface")))
