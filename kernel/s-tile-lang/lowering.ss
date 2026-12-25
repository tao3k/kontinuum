;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language: Multi-Platform POO Tile-IR Lowering Backends Facade
;;; (`kernel/s-tile-lang/lowering.ss`, ADR-0158 Anti-C-Escape Rule 3).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/s-tile-lang`; never import directly.
;;;
;;; Converges `lowering-base.ss` and all 5 hardware backend features (`metal`, `cuda`,
;;; `rocm`, `vulkan`, `ascend` SIMT + Bulk-Pipe) directly under one canonical module.

(import (only-in :clan/poo/object .@ .has? object?)
        "./lowering-base.ss"
        "./features/metal/lowering.ss"
        "./features/cuda/lowering.ss"
        "./features/rocm/lowering.ss"
        "./features/vulkan/lowering.ss"
        "./features/ascend/lowering-simt.ss"
        "./features/ascend/lowering-pipe.ss")

(export
  TileLoweringBase.
  SimtTileLoweringBase.
  BulkPipeTileLoweringBase.
  MetalTileLowering.
  CudaTileLowering.
  RocmTileLowering.
  AscendTileLowering.
  AscendPipeTileLowering.
  VulkanTileLowering.
  tile-lowering-valid?
  resolve-tile-lowering
  resolve-npu-tile-lowering
  all-tile-lowerings)

(def (tile-lowering-valid? lo) => :boolean
  (if (and (object? lo)
           (.has? lo backend-id)
           (let ((bid (.@ lo backend-id)))
             (and (string? bid) (fx> (string-length bid) 0)))
           (let ((em (if (.has? lo execution-model) (.@ lo execution-model) 'simt-warp)))
             (cond
               ((eq? em 'npu-bulk-pipe)
                ;; Theorem 16d: Bulk-Pipe NPU lowering MUST NOT carry SIMT warp-size,
                ;; and MUST declare 16x16x16 Cube fractal, 32B DMA, 512B fractal alignment.
                (and (or (not (.has? lo warp-size)) (not (.@ lo warp-size)))
                     (.has? lo cube-fractal-shape)
                     (equal? (.@ lo cube-fractal-shape) '(16 16 16))
                     (.has? lo dma-align-bytes)
                     (fixnum? (.@ lo dma-align-bytes))
                     (fx>= (.@ lo dma-align-bytes) 32)
                     (.has? lo fractal-align-bytes)
                     (fixnum? (.@ lo fractal-align-bytes))
                     (fx>= (.@ lo fractal-align-bytes) 512)
                     (.has? lo sram-pools-bytes)
                     (pair? (.@ lo sram-pools-bytes))))
               (else
                (and (.has? lo warp-size) (.has? lo warp-shift) (.has? lo warp-mask)
                     (let ((ws (.@ lo warp-size))
                           (sh (.@ lo warp-shift))
                           (mk (.@ lo warp-mask)))
                       (and (fixnum? ws) (fixnum? sh) (fixnum? mk)
                            (or (fx= ws 32) (fx= ws 64))
                            (fx>= sh 5) (fx<= sh 6)
                            (fx= ws (fxarithmetic-shift-left 1 sh))
                            (fx= mk (fx- ws 1)))))))))
    #t
    #f))

(def (all-tile-lowerings)
  (list MetalTileLowering.
        CudaTileLowering.
        RocmTileLowering.
        AscendTileLowering.
        VulkanTileLowering.))

(def (resolve-tile-lowering backend-id)
  (unless (string? backend-id)
    (error "resolve-tile-lowering: backend-id must be a string" backend-id))
  (cond
    ((string=? backend-id "metal")  MetalTileLowering.)
    ((string=? backend-id "cuda")   CudaTileLowering.)
    ((string=? backend-id "rocm")   RocmTileLowering.)
    ((string=? backend-id "ascend") AscendTileLowering.)
    ((string=? backend-id "vulkan") VulkanTileLowering.)
    (else (error "resolve-tile-lowering: unsupported GPU backend" backend-id))))

(def (resolve-npu-tile-lowering backend-id)
  (unless (string? backend-id)
    (error "resolve-npu-tile-lowering: backend-id must be a string" backend-id))
  (cond
    ((or (string=? backend-id "ascend")
         (string=? backend-id "ascend-pipe")
         (string=? backend-id "ascend-910b")
         (string=? backend-id "ascend-910c"))
     AscendPipeTileLowering.)
    (else (resolve-tile-lowering backend-id))))
