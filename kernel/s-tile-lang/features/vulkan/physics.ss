;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Vulkan Compute Subgroup Hardware Physics (`kernel/s-tile-lang/backends/vulkan/physics.ss`).

(import (only-in :clan/poo/object .def force-object)
        "../../target-physics-base.ss")

(export VulkanSubgroupPhysics.)

(.def (VulkanSubgroupPhysics. self [SimtPhysicsBase.])
  profile-id:               'vulkan-subgroup
  hbm-bw-gbps:              400.0
  matrix-tflops:            40.0
  vec-tflops:               16.0
  sram-bytes:               32768
  baseline-launch-floor-us: 3.0
  fused-launch-floor-us:    1.4
  microarch-cliff-factor:   1.25)

(force-object VulkanSubgroupPhysics.)
