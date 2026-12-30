;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../target-backend-base.ss"
        (prefix-in "./lowering.ss" lo.)
        (prefix-in "./physics.ss" ph.)
        (prefix-in "./firewall.ss" fw.))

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
  scheduler-caps:   '(wmma-wgmma tma-cp-async-bulk warp-shuffle)
  certify-cst:      fw.certify-cuda-kernel-cst
  certify-ast:      fw.certify-cuda-kernel-ast
  knowledge-ledger: fw.resolve-cuda-knowledge-ledger)

(.def s-tile-lang-cuda-feature
  feature: 's-tile-lang-cuda
  implementation: 'nvidia-cuda-simt-wmma-tma-backend
  (CudaBackend. := CudaBackend.)
  (lowering := lo.CudaTileLowering.)
  (physics := ph.CudaHopperPhysics.)
  (derive-physics-from-hw-caps := ph.derive-cuda-physics-from-hw-caps)
  (certify-kernel-ast := fw.certify-cuda-kernel-ast)
  (certify-kernel-cst := fw.certify-cuda-kernel-cst)
  (tensorcore-mma-admissible? := fw.cuda-tensorcore-mma-admissible?)
  (adaptive-prefill-crossover := fw.cuda-adaptive-prefill-crossover)
  (select-adaptive-prefill-path := fw.cuda-select-adaptive-prefill-path-by-hw)
  (resolve-knowledge-ledger := fw.resolve-cuda-knowledge-ledger))

(def (EnableSTileLangCuda (inherited :~ object?))
  (.o (:: self inherited)
      (cuda := s-tile-lang-cuda-feature)))
