;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../target-backend-base.ss"
        (prefix-in "./lowering.ss" lo.)
        (prefix-in "./physics.ss" ph.)
        (prefix-in "./firewall.ss" fw.)
        (prefix-in "./primitives.ss" pr.))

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
  (assert-cst-for-nvrtc! := fw.assert-cuda-cst-admitted-for-nvrtc!)
  (tensorcore-mma-admissible? := fw.cuda-tensorcore-mma-admissible?)
  (int8-tc-mma-admissible? := fw.cuda-int8-tc-mma-admissible?)
  (adaptive-prefill-crossover := fw.cuda-adaptive-prefill-crossover)
  (select-adaptive-prefill-path := fw.cuda-select-adaptive-prefill-path-by-hw)
  (select-multisess-q80-tile := fw.cuda-select-multisess-q80-tile)
  (select-multisess-q80-kernel-mode := fw.cuda-select-multisess-q80-kernel-mode)
  (select-moe-down-grouping := fw.cuda-select-moe-down-grouping)
  (gdn-state-storage-mode := fw.cuda-gdn-state-storage-mode)
  (oopp-super32-admit? := fw.cuda-oopp-super32-admit?)
  (multisess-spec-shannon-admit? := fw.cuda-multisess-spec-shannon-admit?)
  (resolve-knowledge-ledger := fw.resolve-cuda-knowledge-ledger)
  (emit-warp-sum-rn := pr.emit-cuda-warp-sum-rn-stmts)
  (emit-warp-sum-rows := pr.emit-cuda-warp-sum-rows-stmts)
  (emit-u4-smem-stage := pr.emit-cuda-u4-smem-stage-stmts)
  (emit-q8sh-load-rows := pr.emit-cuda-q8sh-load-rows-stmts)
  (emit-q80-smem-row-acc := pr.emit-cuda-q80-smem-row-acc-stmts)
  (emit-warp-quant-q8-1 := pr.emit-cuda-warp-quant-q8-1-stmts)
  (emit-portable-compat-prelude := lo.emit-cuda-portable-compat-prelude))

(def (EnableSTileLangCuda (inherited :~ object?))
  (.o (:: self inherited)
      (cuda := s-tile-lang-cuda-feature)))
