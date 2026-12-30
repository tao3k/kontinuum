;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple Silicon Metal Hardware Physics (`kernel/s-tile-lang/features/metal/physics.ss`).
;;; Encodes empirically verified Apple Silicon (M-series) SIMT/AMX microarchitectural
;;; occupancy cliffs, barrier budgets, and anti-regression laws for compile-time CST gating.

(import (only-in :clan/poo/object .def force-object)
        "../../target-physics-base.ss")

(export MetalAppleSiliconPhysics.)

(.def (MetalAppleSiliconPhysics. self [SimtPhysicsBase.])
  profile-id:                    'metal-apple-silicon
  hbm-bw-gbps:                   200.0
  matrix-tflops:                 13.6
  vec-tflops:                    6.8
  sram-bytes:                    32768
  ;; Verified Apple Silicon threadgroup SRAM occupancy cliffs:
  ;;   - `<= 12 KiB` (`12288 B`): high-occupancy `256t` MoE / Q4_0_GPU tier (avoids M2 Pro cliff)
  ;;   - `<= 16 KiB` (`16384 B`): `2` resident threadgroups per GPU core (`16` warps/core)
  ;;   - `<= 24 KiB` (`24576 B`): wide `D = 512` Full-Attention AMX exception tier
  high-occ-256t-sram-cap-bytes:  12288
  dual-tg-sram-cap-bytes:        16384
  wide-attn-sram-cap-bytes:      24576
  ;; Verified barrier & scheduling laws:
  attn-max-barriers-per-tile:    5
  forbid-m16-wks256?:            #t
  forbid-q4gpu-doublebuf-sb?:    #t
  forbid-q4gpu-strided-warp-sb?: #t
  baseline-launch-floor-us:      2.5
  fused-launch-floor-us:         1.2
  microarch-cliff-factor:        1.20)

(force-object MetalAppleSiliconPhysics.)
