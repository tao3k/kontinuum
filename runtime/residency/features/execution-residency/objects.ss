;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +execution-residency)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/substrate-bridge/execution-residency-platforms
        :tao3k/kontinuum/runtime/substrate-bridge/execution-residency-governor)

(export ExecutionResidencyExports
        EnableExecutionResidency)

(def ExecutionResidencyExports
  (.o (feature := 'execution-residency-governor)
      (implementation := 'multi-platform-execution-residency-governor)
      (library := 'tao3k/kontinuum/runtime/residency/features/execution-residency/interface)
      (governor := ExecutionResidencyGovernorProto.)
      (policy := DefaultExecutionResidencyPolicy.)
      (platform-base := ExecutionPlatformBase.)
      (metal-platform := MetalAppleSiliconPlatform.)
      (cuda-platform := CudaHopperBlackwellPlatform.)
      (rocm-platform := RocmCdnaPlatform.)
      (vulkan-platform := VulkanPortablePlatform.)
      (ascend-platform := AscendNpuPlatform.)
      (cpu-platform := CpuSimdPlatform.)
      (register-platform! := register-execution-platform!)
      (resolve-platform := resolve-execution-platform)
      (active-platform := active-execution-platform)
      (set-active-platform! := set-active-execution-platform!)
      (make-handle-pool := new-device-handle-pool)
      (acquire-buf! := device-handle-pool-acquire-buf!)
      (release-buf! := device-handle-pool-release-buf!)
      (telemetry := execution-residency-telemetry-snapshot)))

(def (EnableExecutionResidency (inherited :~ object?))
  (.o (:: self inherited)
      (execution-residency := ExecutionResidencyExports)))
