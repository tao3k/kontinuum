;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal Base Machine POO CLOS-MOP Prototypes (`profiles/platforms/universal.ss`).
;;;
;;; Pure declarative POO prototypes backed by `./specs/universal-machine.json`
;;; (`json-proto MachineProfileSpecContract`) and inheriting `ContractProtocolMixin.`
;;; for CLOS-MOP `contract-and` (`engine-contract-admissible?`) and `policy-append`
;;; (`engine-capabilities`, `engine-diagnostics`) composition across
;;; Hardware x Models x Operators.
;;;
;;; Strictly ZERO `models/`, `runtime/`, `reasoning/`, or `server/` imports
;;; (`PROFILES_IMPORTS_HIGHER=0`).

(import (only-in :clan/poo/object .def .o .@ .mix force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 ContractProtocolMixin.
                 engine-contract-admissible?
                 engine-contract-admissible?$clos-generic
                 engine-capabilities
                 engine-capabilities$clos-generic
                 engine-diagnostics
                 engine-diagnostics$clos-generic)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/model-graph-families
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/profiles/platforms/platform-profile
        "./types.ss"
        "./funcs.ss")

(export
  UniversalMachineSpec
  UniversalModels.
  UniversalOps.
  UniversalMachine.)

(def UniversalMachineSpec
  (json-proto MachineProfileSpecContract "./specs/universal-machine.json"))

(.def (UniversalModels. self [ContractProtocolMixin.])
  feature-name:        'platform-models-catalog
  implementation-name: 'clos-mop-universal-models
  zero-ulp-exact?:     #t
  extension-id:        (.@ UniversalMachineSpec models-ext-id)
  qwen2:               Qwen2Profile.
  qwen3:               Qwen3Profile.
  qwen35:              Qwen35Profile.
  qwen4:               Qwen4Profile.
  gemma4:              Gemma4Profile.
  catalog:             (list (cons 'qwen2  (.@ self qwen2))
                             (cons 'qwen3  (.@ self qwen3))
                             (cons 'qwen35 (.@ self qwen35))
                             (cons 'qwen4  (.@ self qwen4))
                             (cons 'gemma4 (.@ self gemma4)))
  .resolve:            (lambda (arch) (resolve-models-catalog self arch))
  .validate:           (lambda () (validate-platform-models! self)))

(.def (UniversalOps. self [ContractProtocolMixin.])
  feature-name:            'platform-ops-catalog
  implementation-name:     'clos-mop-universal-ops
  zero-ulp-exact?:         #t
  extension-id:            (.@ UniversalMachineSpec ops-ext-id)
  ops:                     (append +paired-k-verify-op-catalog+
                                   +paired-k-shortlist-op-catalog+
                                   +paired-k-mega-op-catalog+
                                   +zshift-hoisted-op-catalog+)
  coalesced-narrow-factor: (.@ UniversalMachineSpec coalesced-narrow-factor)
  zero-shift-factor:       (.@ UniversalMachineSpec zero-shift-factor)
  fp32-epilogue-factor:    (.@ UniversalMachineSpec fp32-epilogue-factor)
  ;; Native POO memoized computed slots: computed ONCE per ops prototype and
  ;; automatically recomputed whenever any child refines `ops:` or factors via `=>`!
  descriptors:             (platform-ops-descriptors self)
  calibration:             (platform-ops-calibration self)
  .descriptors:            (lambda () (.@ self descriptors))
  .calibration:            (lambda () (.@ self calibration))
  .validate:               (lambda (hw) (validate-platform-ops! self hw)))

(.def (UniversalMachine. self [ContractProtocolMixin.])
  feature-name:        'universal-machine-profile
  implementation-name: 'clos-mop-universal-machine
  zero-ulp-exact?:     #t
  platform-id:         (.@ UniversalMachineSpec platform-id)
  adaptation-tier:     (.@ UniversalMachineSpec adaptation-tier)
  hardware:            UnifiedAmxProfile.
  models:              UniversalModels.
  ops:                 (.mix (.o ops: => (lambda (xs) (filter-hw-admissible-ops xs (.@ self hardware))))
                             UniversalOps.)
  op-limits:           (tile-op-limits-from-hardware (.@ self hardware))
  .validate:           (lambda () (validate-machine-profile! self))
  .resolve-model:      (lambda (arch) (resolve-models-catalog (.@ self models) arch))
  .solve-tile:         (lambda (op-kind dtype B N K (sxhalf? #t) (require-0ulp-body? #t))
                         (solve-machine-tile self op-kind dtype B N K sxhalf? require-0ulp-body?))
  .synthesize-op:      (lambda (spec-or-json) (synthesize-machine-op self spec-or-json))
  .explain:            (lambda () (explain-machine-profile self)))

;; Authentic CLOS-MOP `contract-and` & `policy-append` methods on
;; `+std-contract-protocol+` for `UniversalModels.`, `UniversalOps.`,
;; and `UniversalMachine.` (plus all C3-MRO descendants such as
;; `AppleSiliconProMachine.` and `CudaTensorMachine.`).
(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype UniversalModels.)) _ctx)
      (qualifier (contract-and))
      (element? PlatformModelsContract m))

    (.defmethod (engine-capabilities (m (prototype UniversalModels.)))
      (qualifier policy-append)
      (list (.@ m extension-id)))

    (.defmethod (engine-diagnostics (m (prototype UniversalModels.)) _ctx)
      (qualifier policy-append)
      (list (cons 'models-ext (.@ m extension-id))
            (cons 'model-count (length (.@ m catalog)))))

    (.defmethod (engine-contract-admissible? (o (prototype UniversalOps.)) _ctx)
      (qualifier (contract-and))
      (element? PlatformOpsContract o))

    (.defmethod (engine-capabilities (o (prototype UniversalOps.)))
      (qualifier policy-append)
      (list (.@ o extension-id)))

    (.defmethod (engine-diagnostics (o (prototype UniversalOps.)) _ctx)
      (qualifier policy-append)
      (list (cons 'ops-ext (.@ o extension-id))
            (cons 'op-count (length (.@ o ops)))))

    (.defmethod (engine-contract-admissible? (mach (prototype UniversalMachine.)) ctx)
      (qualifier (contract-and))
      (and (element? MachineProfileContract mach)
           (element? AcceleratorProfileContract (.@ mach hardware))
           (engine-contract-admissible? (.@ mach models) ctx)
           (engine-contract-admissible? (.@ mach ops) ctx)))

    (.defmethod (engine-capabilities (mach (prototype UniversalMachine.)))
      (qualifier policy-append)
      (list (.@ mach platform-id) (.@ mach adaptation-tier)))

    (.defmethod (engine-diagnostics (mach (prototype UniversalMachine.)) _ctx)
      (qualifier policy-append)
      (list (cons 'platform-id (.@ mach platform-id))
            (cons 'adaptation-tier (.@ mach adaptation-tier))
            (cons 'core-sram-bytes (.@ (.@ mach hardware) core-sram-bytes))))))

(for-each force-object (list UniversalMachineSpec UniversalModels. UniversalOps.))
(register-universal-machine-base! UniversalMachine.)
