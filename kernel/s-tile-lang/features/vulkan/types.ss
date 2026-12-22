;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export STileLangVulkanFeatureScopeType)

(def STileLangVulkanFeatureScopeType
  (make-feature-scope-contract
    'kernel/s-tile-lang/vulkan-feature-scope
    'vulkan
    's-tile-lang-vulkan
    'vulkan-spirv-subgroup-coopmat-backend
    required-export-slot: 'VulkanBackend.))
