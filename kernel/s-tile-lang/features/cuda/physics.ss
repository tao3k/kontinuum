;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NVIDIA CUDA Hardware Physics (`kernel/s-tile-lang/backends/cuda/physics.ss`).

(import (only-in :clan/poo/object .def force-object)
        "../../target-physics-base.ss")

(export CudaHopperPhysics.)

(.def (CudaHopperPhysics. self [SimtPhysicsBase.])
  profile-id:               'cuda-hopper
  hbm-bw-gbps:              3350.0
  matrix-tflops:            989.0
  vec-tflops:               67.0
  sram-bytes:               232448
  baseline-launch-floor-us: 2.4
  fused-launch-floor-us:    1.1
  microarch-cliff-factor:   1.30)

(force-object CudaHopperPhysics.)
