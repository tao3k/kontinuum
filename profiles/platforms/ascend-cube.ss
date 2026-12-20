;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Huawei Ascend Discrete-Cube NPU Machine Profile (`profiles/platforms/ascend-cube.ss`).
;;;
;;; Pure declarative native POO extension backed by `./specs/ascend-discrete-cube-machine.json`
;;; and `DiscreteCubeProfile.` (`./specs/discrete-cube.json`).
;;; Composes via native C3-MRO precedence list `@ [AscendCubeOpsExt. UniversalMachine.]`
;;; with `=>` slot refinement. Zero operational functions or hardcoded constants.

(import (only-in :clan/poo/object .def .o .@ .mix force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
                 +cbn-verify-op-catalog+)
        :tao3k/kontinuum/profiles/platforms/platform-profile
        "./types.ss"
        "./universal.ss")

(export
  AscendCubeMachineSpec
  AscendCubeOpsExt.
  AscendCubeMachine.
  ascend-cube-factor-known?
  ascend-cube-factor-ref
  ascend-cube-op-count
  ascend-cube-spec-valid?
  ascend-cube-machine-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def AscendCubeMachineSpec
  (let ((spec (json-proto MachineProfileSpecContract "./specs/ascend-discrete-cube-machine.json")))
    (force-object spec)
    (validate-machine-profile-spec! spec)
    spec))

(.def (AscendCubeOpsExt. self [])
  ops: => (lambda (base-ops)
            (.mix (.o extension-id:            (.@ AscendCubeMachineSpec ops-ext-id)
                      coalesced-narrow-factor: (.@ AscendCubeMachineSpec coalesced-narrow-factor)
                      zero-shift-factor:       (.@ AscendCubeMachineSpec zero-shift-factor)
                      fp32-epilogue-factor:    (.@ AscendCubeMachineSpec fp32-epilogue-factor)
                      ops: => (lambda (xs) (append +cbn-verify-op-catalog+ xs)))
                  base-ops)))

(.def (AscendCubeMachine. @ [AscendCubeOpsExt. UniversalMachine.])
  platform-id:     (.@ AscendCubeMachineSpec platform-id)
  adaptation-tier: (.@ AscendCubeMachineSpec adaptation-tier)
  hardware:        DiscreteCubeProfile.)

;; Eagerly materialize concrete machine & nested slices at load time for
;; zero-overhead O(1) slot access and lock-free multicore read safety.
(for-each force-object
          (list AscendCubeMachine.
                (.@ AscendCubeMachine. models)
                (.@ AscendCubeMachine. ops)
                (.@ AscendCubeMachine. hardware)))

;; Load-time immutable O(1) `eq?` LUT of numeric calibration factors & op count.
(def +ascend-cube-factor-lut+
  (let ((ht (make-hash-table-eq size: 8)))
    (hash-put! ht 'gemma-default-softcap   (exact->inexact (.@ AscendCubeMachineSpec gemma-default-softcap)))
    (hash-put! ht 'coalesced-narrow-factor (exact->inexact (.@ AscendCubeMachineSpec coalesced-narrow-factor)))
    (hash-put! ht 'zero-shift-factor       (exact->inexact (.@ AscendCubeMachineSpec zero-shift-factor)))
    (hash-put! ht 'fp32-epilogue-factor    (exact->inexact (.@ AscendCubeMachineSpec fp32-epilogue-factor)))
    ht))

(def +ascend-cube-op-count+
  (length (.@ (.@ AscendCubeMachine. ops) ops)))

(def (ascend-cube-factor-known? key) => :boolean
  (if (and (symbol? key) (hash-key? +ascend-cube-factor-lut+ key)) #t #f))

(def (ascend-cube-factor-ref key) => :flonum
  (let ((v (and (symbol? key) (hash-get +ascend-cube-factor-lut+ key))))
    (:- (if (flonum? v)
          v
          (error "unknown AscendCube calibration factor" key))
        :flonum)))

(def (ascend-cube-op-count) => :fixnum
  (:- +ascend-cube-op-count+ :fixnum))

(def (ascend-cube-spec-valid? spec) => :boolean
  (machine-profile-spec-valid? spec))

(def (ascend-cube-machine-sealed?) => :boolean
  (let* ((ops-obj (.@ AscendCubeMachine. ops))
         (ops-xs  (.@ ops-obj ops))
         (cbn-n   (length +cbn-verify-op-catalog+)))
    (and (machine-profile-spec-valid? AscendCubeMachineSpec)
         (eq? (.@ AscendCubeMachine. platform-id)
              (.@ AscendCubeMachineSpec platform-id))
         (eq? (.@ AscendCubeMachine. adaptation-tier)
              (.@ AscendCubeMachineSpec adaptation-tier))
         (eq? (.@ AscendCubeMachine. hardware) DiscreteCubeProfile.)
         (eq? (.@ ops-obj extension-id)
              (.@ AscendCubeMachineSpec ops-ext-id))
         (fx>= (length ops-xs) cbn-n)
         (fx= +ascend-cube-op-count+ (length ops-xs)))))
