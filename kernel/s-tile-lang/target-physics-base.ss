;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Abstract Multi-Target Hardware Physics Base Prototypes
;;; (`kernel/s-tile-lang/target-physics-base.ss`).
;;; Shared root for all 5 hardware backend packs under `backends/{metal,cuda,rocm,vulkan,ascend}/`.
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/compiler/abi/c/npu-audit)

(export
  TargetPhysicsBase.
  SimtPhysicsBase.
  NpuPhysicsBase.)

(declare (block) (standard-bindings) (extended-bindings))

;; Universal backend-agnostic hardware physics root for all S-Tile-Lang targets.
(.def (TargetPhysicsBase. self [])
  profile-id:               'target-generic
  device-class:             'generic
  hbm-bw-gbps:              800.0
  matrix-tflops:            100.0
  vec-tflops:               20.0
  sram-bytes:               65536
  baseline-launch-floor-us: 2.0
  fused-launch-floor-us:    1.0
  microarch-cliff-factor:   1.0)

;; GPU / SIMT hardware physics family (Metal, CUDA, ROCm, Vulkan).
(.def (SimtPhysicsBase. self [TargetPhysicsBase.])
  profile-id:               'simt-generic
  device-class:             'gpu
  warp-width:               32
  sram-bytes:               32768
  smem-bank-penalty:        1.85
  baseline-launch-floor-us: 2.2
  fused-launch-floor-us:    1.1
  microarch-cliff-factor:   1.25)

;; Bulk-Pipe NPU hardware physics family (Ascend DaVinci, TPU, XDNA).
(.def (NpuPhysicsBase. self [TargetPhysicsBase.])
  profile-id:         'npu-generic
  device-class:       'npu
  sram-pools-bytes:   +c-npu-910b-sram-pools-bytes+
  sram-bytes:         (.@ self ub-static-hang-cap-bytes)
  hbm-bw-gbps:        1600.0
  l2-bw-gbps:         6400.0
  l1-bw-gbps:         8000.0
  ub-bw-gbps:         6400.0
  cube-tflops:        280.0
  matrix-tflops:      (.@ self cube-tflops)
  vec-tflops:         35.0
  aic-to-aiv-ratio:   2
  flag-sync-us:       0.004
  cross-core-sync-us: 0.08
  pipe-all-drain-us:  0.45
  l2-write-line-bytes:         512
  l2-sub512-rmw-factor:        1.667
  ub-bank-groups:              4
  ub-same-bank-penalty:        1.94
  dma-2d-strided-cliff-factor: 3.54
  ub-static-hang-cap-bytes:    180224
  bare-cce-launch-floor-us:    0.85
  tpipe-launch-floor-us:       1.80
  baseline-launch-floor-us:    (.@ self tpipe-launch-floor-us)
  fused-launch-floor-us:       (.@ self bare-cce-launch-floor-us)
  microarch-cliff-factor:      (.@ self l2-sub512-rmw-factor))

(for-each force-object (list TargetPhysicsBase. SimtPhysicsBase. NpuPhysicsBase.))
