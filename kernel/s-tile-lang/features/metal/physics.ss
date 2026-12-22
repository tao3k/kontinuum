;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple Silicon Metal Hardware Physics (`kernel/s-tile-lang/backends/metal/physics.ss`).

(import (only-in :clan/poo/object .def force-object)
        "../../target-physics-base.ss")

(export MetalAppleSiliconPhysics.)

(.def (MetalAppleSiliconPhysics. self [SimtPhysicsBase.])
  profile-id:               'metal-apple-silicon
  hbm-bw-gbps:              546.0
  matrix-tflops:            54.0
  vec-tflops:               27.0
  sram-bytes:               32768
  baseline-launch-floor-us: 2.5
  fused-launch-floor-us:    1.2
  microarch-cliff-factor:   1.20)

(force-object MetalAppleSiliconPhysics.)
