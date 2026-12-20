;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified POO Public Entry for `Kernel.STileLang` (`kernel/s-tile-lang/objects.ss`):
;;; Single import facade converging ALL abstract S-Tile-Lang capabilities
;;; (prototypes, types, portable IR macros, multi-backend lowerings, 5-tier NPU
;;; memory algebra, verified geometry, contracts, static CST/NPU audits, and
;;; zero-hardware 5-Pipe Gantt simulation) under `:tao3k/kontinuum/kernel/s-tile-lang/objects`
;;; and the extensible `STileLang.` POO prototype.

(import (only-in :clan/poo/object .def .o force-object)
        "npu-memory.ss"
        "lowering.ss"
        "syntax.ss"
        "geometry.ss"
        "contract.ss"
        "pipe-loop.ss"
        "npu-physics.ss"
        "pipe-gantt.ss"
        "npu-pareto.ss"
        "types.ss"
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        (only-in :tao3k/kontinuum/compiler/abi/c/tree c-tree->string)
        :tao3k/kontinuum/compiler/abi/c/npu-audit
        :tao3k/kontinuum/compiler/abi/c/audit)

(export
  STileLang.
  (import: "npu-memory.ss")
  (import: "lowering.ss")
  (import: "syntax.ss")
  (import: "geometry.ss")
  (import: "contract.ss")
  (import: "pipe-loop.ss")
  (import: "npu-physics.ss")
  (import: "pipe-gantt.ss")
  (import: "npu-pareto.ss")
  (import: "types.ss")
  (import: :tao3k/kontinuum/compiler/abi/c/npu-audit)
  (struct-out c-tree-resource-report)
  tile-kernel-ast->c-tree
  c-tree->string
  c-tree-validate!
  c-tree-audit-0ulp-clean?
  c-tree-audit-0ulp-report
  analyze-c-tree-resources)

;; Convergent `:clan/poo`-style prototype facade: ONE extensible object exposing
;; backends, multi-SKU physics, NPU memory algebra, ping-pong K-loops, CST lowering,
;; static audits, and CST event-DAG Gantt simulation.
(.def (STileLang. self)
  identity: 's-tile-lang
  backends: (.o base:        TileLoweringBase.
                metal:       MetalTileLowering.
                cuda:        CudaTileLowering.
                rocm:        RocmTileLowering.
                ascend:      AscendTileLowering.
                ascend-pipe: AscendPipeTileLowering.
                vulkan:      VulkanTileLowering.)
  physics:  (.o base:        NpuPhysicsBase.
                ascend-910b: Ascend910BPhysics.
                ascend-910c: Ascend910CPhysics.
                tpu-v5e:     TpuV5ePhysics.
                xdna2:       Xdna2Physics.)
  .resolve:           resolve-tile-lowering
  .resolve-npu:       resolve-npu-tile-lowering
  .resolve-physics:   resolve-npu-physics
  .all-backends:      all-tile-lowerings
  .all-physics:       all-npu-physics-profiles
  .tile-desc:         make-checked-npu-tile-desc
  .dma-pipe:          npu-pipe-for-route
  .emit-kloop:        emit-npu-pingpong-kloop-stmts
  .emit-kloop-kernel: emit-npu-pingpong-gemm-kernel-ast
  .lower-cst:         tile-kernel-ast->c-tree
  .render-cst:        c-tree->string
  .validate-cst!:     c-tree-validate!
  .audit-0ulp?:       c-tree-audit-0ulp-clean?
  .audit-npu-pipe?:   c-tree-audit-npu-pipe-deadlock-free?
  .audit-sram-pools:  c-tree-audit-sram-pools
  .audit-npu-cst:
    (lambda (tree (db 2) (budgets +c-npu-910b-sram-pools-bytes+))
      (analyze-c-tree-resources tree
        sram-pools-bytes: budgets
        double-buffer: db
        require-audit-0ulp?: #t
        require-npu-pipe-audit?: #t))
  .extract-cst-dag:    extract-c-tree-npu-event-dag
  .simulate-gantt:     simulate-npu-5pipe-gantt
  .simulate-cst-gantt: simulate-c-tree-npu-5pipe-gantt
  .analyze-bottleneck: analyze-cst-npu-bottleneck
  .auto-tune-npu:      auto-tune-npu-tile-schedule)

(force-object STileLang.)
