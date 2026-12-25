;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../target-backend-base.ss"
        (prefix-in "./lowering.ss" lo.)
        (prefix-in "./physics.ss" ph.))

(export VulkanBackend. s-tile-lang-vulkan-feature EnableSTileLangVulkan)

(.def (VulkanBackend. self [TargetBackendBase.])
  backend-id:       "vulkan"
  backend-sym:      'vulkan
  device-class:     'gpu
  execution-models: '(simt-warp)
  lowering:         lo.VulkanTileLowering.
  pipe-lowering:    #f
  physics:          ph.VulkanSubgroupPhysics.
  physics-profiles: (list ph.VulkanSubgroupPhysics.)
  csrc-dir:         "csrc/backends/vulkan"
  scheduler-caps:   '(spirv-subgroup cooperative-matrix-8x8 ssbo-push-constants))

(.def s-tile-lang-vulkan-feature
  feature: 's-tile-lang-vulkan
  implementation: 'vulkan-spirv-subgroup-coopmat-backend
  (VulkanBackend. := VulkanBackend.)
  (lowering := lo.VulkanTileLowering.)
  (physics := ph.VulkanSubgroupPhysics.))

(def (EnableSTileLangVulkan (inherited :~ object?))
  (.o (:: self inherited)
      (vulkan := s-tile-lang-vulkan-feature)))
