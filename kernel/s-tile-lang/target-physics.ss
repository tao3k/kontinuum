;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Multi-Target Hardware Physics Aggregator (`kernel/s-tile-lang/target-physics.ss`).
;;; Canonical per-target physics prototypes live in `kernel/s-tile-lang/features/{metal,cuda,rocm,vulkan,ascend}/physics.ss`.

(import (only-in :clan/poo/object object?)
        "./target-physics-base.ss"
        "./features/metal/physics.ss"
        "./features/cuda/physics.ss"
        "./features/rocm/physics.ss"
        "./features/vulkan/physics.ss"
        "./features/ascend/physics.ss")

(export
  (import: "./target-physics-base.ss")
  (import: "./features/metal/physics.ss")
  (import: "./features/cuda/physics.ss")
  (import: "./features/rocm/physics.ss")
  (import: "./features/vulkan/physics.ss")
  (import: "./features/ascend/physics.ss")
  all-target-physics-profiles
  resolve-target-physics)

(def (all-target-physics-profiles)
  (list MetalAppleSiliconPhysics. CudaHopperPhysics. RocmCdnaPhysics.
        VulkanSubgroupPhysics. Ascend910BPhysics. Ascend910CPhysics.
        TpuV5ePhysics. Xdna2Physics.))

(def (resolve-target-physics profile-id (override #f))
  (let* ((psym (cond ((object? profile-id) #f)
                     ((symbol? profile-id) profile-id)
                     ((string? profile-id) (string->symbol profile-id))
                     (else (error "resolve-target-physics: profile-id must be symbol, string, or physics object" profile-id)))))
    (cond
      ((object? profile-id) profile-id)
      ((eq? psym 'metal-apple-silicon) MetalAppleSiliconPhysics.)
      ((eq? psym 'cuda-hopper)         CudaHopperPhysics.)
      ((eq? psym 'rocm-cdna)           RocmCdnaPhysics.)
      ((eq? psym 'vulkan-subgroup)     VulkanSubgroupPhysics.)
      (else (resolve-npu-physics profile-id override)))))
