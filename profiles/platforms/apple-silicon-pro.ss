;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; macOS Apple Silicon Pro Machine Profile (`profiles/platforms/apple-silicon-pro.ss`).
;;;
;;; Pure declarative native POO extension backed by `./specs/apple-silicon-pro-machine.json`.
;;; Composes orthogonal `models` and `ops` extension prototypes directly in the
;;; native C3-MRO precedence list `@ [...]` using `=>` slot refinement.
;;; Zero operational functions, zero parsing, zero hardcoded tuning constants.

(import (only-in :clan/poo/object .def .o .@ .mix force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
                 +cbn-verify-op-catalog+)
        :tao3k/kontinuum/profiles/platforms/platform-profile
        "./types.ss"
        "./universal.ss")

(export
  AppleSiliconProMachineSpec
  AppleSiliconProModelsExt.
  AppleSiliconProOpsExt.
  AppleSiliconProMachine.
  apple-silicon-pro-factor-known?
  apple-silicon-pro-factor-ref
  apple-silicon-pro-op-count
  apple-silicon-pro-spec-valid?
  apple-silicon-pro-machine-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def AppleSiliconProMachineSpec
  (let ((spec (json-proto MachineProfileSpecContract "./specs/apple-silicon-pro-machine.json")))
    (force-object spec)
    (validate-machine-profile-spec! spec)
    spec))

(.def (AppleSiliconProModelsExt. self [])
  models: => (lambda (base-models)
               (.mix (.o extension-id: (.@ AppleSiliconProMachineSpec models-ext-id)
                         gemma4: => (lambda (m)
                                      (.mix (.o default-softcap: (.@ AppleSiliconProMachineSpec gemma-default-softcap)) m)))
                     base-models)))

(.def (AppleSiliconProOpsExt. self [])
  ops: => (lambda (base-ops)
            (.mix (.o extension-id:            (.@ AppleSiliconProMachineSpec ops-ext-id)
                      coalesced-narrow-factor: (.@ AppleSiliconProMachineSpec coalesced-narrow-factor)
                      zero-shift-factor:       (.@ AppleSiliconProMachineSpec zero-shift-factor)
                      fp32-epilogue-factor:    (.@ AppleSiliconProMachineSpec fp32-epilogue-factor)
                      ops: => (lambda (xs) (append +cbn-verify-op-catalog+ xs)))
                  base-ops)))

(.def (AppleSiliconProMachine. @ [AppleSiliconProModelsExt. AppleSiliconProOpsExt. UniversalMachine.])
  platform-id:     (.@ AppleSiliconProMachineSpec platform-id)
  adaptation-tier: (.@ AppleSiliconProMachineSpec adaptation-tier)
  hardware:        UnifiedAmxProfile.)

;; Eagerly materialize concrete machine & nested slices at load time for
;; zero-overhead O(1) slot access and lock-free multicore read safety.
(for-each force-object
          (list AppleSiliconProMachine.
                (.@ AppleSiliconProMachine. models)
                (.@ AppleSiliconProMachine. ops)
                (.@ AppleSiliconProMachine. hardware)))

;; Load-time immutable O(1) `eq?` LUT of numeric calibration factors & op count.
(def +apple-silicon-pro-factor-lut+
  (let ((ht (make-hash-table-eq size: 8)))
    (hash-put! ht 'gemma-default-softcap   (exact->inexact (.@ AppleSiliconProMachineSpec gemma-default-softcap)))
    (hash-put! ht 'coalesced-narrow-factor (exact->inexact (.@ AppleSiliconProMachineSpec coalesced-narrow-factor)))
    (hash-put! ht 'zero-shift-factor       (exact->inexact (.@ AppleSiliconProMachineSpec zero-shift-factor)))
    (hash-put! ht 'fp32-epilogue-factor    (exact->inexact (.@ AppleSiliconProMachineSpec fp32-epilogue-factor)))
    ht))

(def +apple-silicon-pro-op-count+
  (length (.@ (.@ AppleSiliconProMachine. ops) ops)))

(def (apple-silicon-pro-factor-known? key) => :boolean
  (if (and (symbol? key) (hash-key? +apple-silicon-pro-factor-lut+ key)) #t #f))

(def (apple-silicon-pro-factor-ref key) => :flonum
  (let ((v (and (symbol? key) (hash-get +apple-silicon-pro-factor-lut+ key))))
    (:- (if (flonum? v)
          v
          (error "unknown AppleSiliconPro calibration factor" key))
        :flonum)))

(def (apple-silicon-pro-op-count) => :fixnum
  (:- +apple-silicon-pro-op-count+ :fixnum))

(def (apple-silicon-pro-spec-valid? spec) => :boolean
  (machine-profile-spec-valid? spec))

(def (apple-silicon-pro-machine-sealed?) => :boolean
  (let* ((ops-obj (.@ AppleSiliconProMachine. ops))
         (mod-obj (.@ AppleSiliconProMachine. models))
         (ops-xs  (.@ ops-obj ops))
         (cbn-n   (length +cbn-verify-op-catalog+)))
    (and (machine-profile-spec-valid? AppleSiliconProMachineSpec)
         (eq? (.@ AppleSiliconProMachine. platform-id)
              (.@ AppleSiliconProMachineSpec platform-id))
         (eq? (.@ AppleSiliconProMachine. adaptation-tier)
              (.@ AppleSiliconProMachineSpec adaptation-tier))
         (eq? (.@ AppleSiliconProMachine. hardware) UnifiedAmxProfile.)
         (eq? (.@ mod-obj extension-id)
              (.@ AppleSiliconProMachineSpec models-ext-id))
         (eq? (.@ ops-obj extension-id)
              (.@ AppleSiliconProMachineSpec ops-ext-id))
         (fx>= (length ops-xs) cbn-n)
         (fx= +apple-silicon-pro-op-count+ (length ops-xs)))))
