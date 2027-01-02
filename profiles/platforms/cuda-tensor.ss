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
  CudaTensorMachine.
  cuda-tensor-factor-known?
  cuda-tensor-factor-ref
  cuda-tensor-op-count
  cuda-tensor-spec-valid?
  cuda-tensor-machine-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def CudaTensorMachineSpec
  (let ((spec (json-proto MachineProfileSpecContract "./specs/cuda-tensor-machine.json")))
    (force-object spec)
    (validate-machine-profile-spec! spec)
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

;; Eagerly materialize concrete machine & nested slices at load time for
;; zero-overhead O(1) slot access and lock-free multicore read safety.
(for-each force-object
          (list CudaTensorMachine.
                (.@ CudaTensorMachine. models)
                (.@ CudaTensorMachine. ops)
                (.@ CudaTensorMachine. hardware)))

;; Load-time immutable O(1) `eq?` LUT of numeric calibration factors & op count.
(def +cuda-tensor-factor-lut+
  (let ((ht (make-hash-table-eq size: 8)))
    (hash-put! ht 'gemma-default-softcap   (exact->inexact (.@ CudaTensorMachineSpec gemma-default-softcap)))
    (hash-put! ht 'coalesced-narrow-factor (exact->inexact (.@ CudaTensorMachineSpec coalesced-narrow-factor)))
    (hash-put! ht 'zero-shift-factor       (exact->inexact (.@ CudaTensorMachineSpec zero-shift-factor)))
    (hash-put! ht 'fp32-epilogue-factor    (exact->inexact (.@ CudaTensorMachineSpec fp32-epilogue-factor)))
    ht))

(def +cuda-tensor-op-count+
  (length (.@ (.@ CudaTensorMachine. ops) ops)))

(def (cuda-tensor-factor-known? key) => :boolean
  (if (and (symbol? key) (hash-key? +cuda-tensor-factor-lut+ key)) #t #f))

(def (cuda-tensor-factor-ref key) => :flonum
  (let ((v (and (symbol? key) (hash-get +cuda-tensor-factor-lut+ key))))
    (:- (if (flonum? v)
          v
          (error "unknown CudaTensor calibration factor" key))
        :flonum)))

(def (cuda-tensor-op-count) => :fixnum
  (:- +cuda-tensor-op-count+ :fixnum))

(def (cuda-tensor-spec-valid? spec) => :boolean
  (machine-profile-spec-valid? spec))

(def (cuda-tensor-machine-sealed?) => :boolean
  (let* ((ops-obj (.@ CudaTensorMachine. ops))
         (ops-xs  (.@ ops-obj ops))
         (cbn-n   (length +cbn-verify-op-catalog+)))
    (and (machine-profile-spec-valid? CudaTensorMachineSpec)
         (eq? (.@ CudaTensorMachine. platform-id)
              (.@ CudaTensorMachineSpec platform-id))
         (eq? (.@ CudaTensorMachine. adaptation-tier)
              (.@ CudaTensorMachineSpec adaptation-tier))
         (eq? (.@ CudaTensorMachine. hardware) DiscreteTensorProfile.)
         (eq? (.@ ops-obj extension-id)
              (.@ CudaTensorMachineSpec ops-ext-id))
         (fx>= (length ops-xs) cbn-n)
         (fx= +cuda-tensor-op-count+ (length ops-xs)))))
