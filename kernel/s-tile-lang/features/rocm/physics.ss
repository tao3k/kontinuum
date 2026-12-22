;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; AMD ROCm CDNA Hardware Physics (`kernel/s-tile-lang/backends/rocm/physics.ss`).

(import (only-in :clan/poo/object .def force-object)
        "../../target-physics-base.ss")

(export RocmCdnaPhysics.)

(.def (RocmCdnaPhysics. self [SimtPhysicsBase.])
  profile-id:               'rocm-cdna
  warp-width:               64
  hbm-bw-gbps:              5300.0
  matrix-tflops:            1307.0
  vec-tflops:               163.0
  sram-bytes:               65536
  baseline-launch-floor-us: 2.8
  fused-launch-floor-us:    1.2
  microarch-cliff-factor:   1.30)

(force-object RocmCdnaPhysics.)
