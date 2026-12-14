;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NVIDIA CUDA Discrete-Tensor Machine Profile (`profiles/platforms/cuda-tensor.ss`).
;;;
;;; Pure declarative native POO extension backed by `./specs/cuda-tensor-machine.json`.
;;; Composes via native C3-MRO precedence list `@ [CudaTensorOpsExt. UniversalMachine.]`
;;; with `=>` slot refinement. Zero operational functions or hardcoded constants.

(import (only-in :clan/poo/object .def .o .@ .mix force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
                 +cbn-verify-op-catalog+)
        :tao3k/kontinuum/profiles/platforms/platform-profile
        "./types.ss"
        "./universal.ss")

(export
  CudaTensorMachineSpec
  CudaTensorOpsExt.
  CudaTensorMachine.)

(def CudaTensorMachineSpec
  (let ((spec (json-proto MachineProfileSpecContract "./specs/cuda-tensor-machine.json")))
    (force-object spec)
    spec))

(.def (CudaTensorOpsExt. self [])
  ops: => (lambda (base-ops)
            (.mix (.o extension-id:            (.@ CudaTensorMachineSpec ops-ext-id)
                      coalesced-narrow-factor: (.@ CudaTensorMachineSpec coalesced-narrow-factor)
                      zero-shift-factor:       (.@ CudaTensorMachineSpec zero-shift-factor)
                      fp32-epilogue-factor:    (.@ CudaTensorMachineSpec fp32-epilogue-factor)
                      ops: => (lambda (xs) (append +cbn-verify-op-catalog+ xs)))
                  base-ops)))

(.def (CudaTensorMachine. @ [CudaTensorOpsExt. UniversalMachine.])
  platform-id:     (.@ CudaTensorMachineSpec platform-id)
  adaptation-tier: (.@ CudaTensorMachineSpec adaptation-tier)
  hardware:        DiscreteTensorProfile.)
