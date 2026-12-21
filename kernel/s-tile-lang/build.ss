;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Yuanxu Build role for `Kernel.STileLang` (`kernel/s-tile-lang`).
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("receipt-base"
        "npu-memory"
        "lowering-base"
        "lowering-simt"
        "lowering-npu"
        "lowering"
        "syntax"
        "geometry-layout"
        "geometry-mma"
        "geometry-plans"
        "geometry"
        "contract"
        "pipe-loop"
        "npu-physics"
        "pipe-dag"
        "pipe-gantt"
        "npu-shadow-firewall"
        "pipe-session"
        "sram-lifetime"
        "tail-split"
        "npu-pareto"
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
