;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../target-backend-base.ss"
        (prefix-in "./lowering.ss" lo.)
        (prefix-in "./physics.ss" ph.))

(export CudaBackend. s-tile-lang-cuda-feature EnableSTileLangCuda)

(.def (CudaBackend. self [TargetBackendBase.])
  backend-id:       "cuda"
  backend-sym:      'cuda
  device-class:     'gpu
  execution-models: '(simt-warp)
  lowering:         lo.CudaTileLowering.
  pipe-lowering:    #f
  physics:          ph.CudaHopperPhysics.
  physics-profiles: (list ph.CudaHopperPhysics.)
  csrc-dir:         "csrc/backends/cuda"
  scheduler-caps:   '(wmma-wgmma tma-cp-async-bulk warp-shuffle))

(.def s-tile-lang-cuda-feature
  feature: 's-tile-lang-cuda
  implementation: 'nvidia-cuda-simt-wmma-tma-backend
  (CudaBackend. := CudaBackend.)
  (lowering := lo.CudaTileLowering.)
  (physics := ph.CudaHopperPhysics.))

(def (EnableSTileLangCuda (inherited :~ object?))
  (.o (:: self inherited)
      (cuda := s-tile-lang-cuda-feature)))
