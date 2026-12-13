;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal Base Machine POO Prototypes (`profiles/platforms/universal.ss`).
;;;
;;; Pure declarative POO prototypes backed by `./specs/universal-machine.json`
;;; (`json-proto MachineProfileSpecContract`). All operational logic lives in
;;; `./funcs.ss`; all contracts live in `./types.ss`.

(import (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/models/qwen/profiles
        :tao3k/kontinuum/models/gemma/profiles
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

(.def (UniversalModels. self [])
  extension-id: (.@ UniversalMachineSpec models-ext-id)
  qwen2:   Qwen2Profile.
  qwen3:   Qwen3Profile.
  qwen35:  Qwen35Profile.
  qwen4:   Qwen4Profile.
  gemma4:  Gemma4Profile.
  catalog: (list (cons 'qwen2  (.@ self qwen2))
                 (cons 'qwen3  (.@ self qwen3))
                 (cons 'qwen35 (.@ self qwen35))
                 (cons 'qwen4  (.@ self qwen4))
                 (cons 'gemma4 (.@ self gemma4)))
  .resolve:  (lambda (arch) (resolve-models-catalog self arch))
  .validate: (lambda () (validate-platform-models! self)))

(.def (UniversalOps. self [])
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
  descriptors:  (platform-ops-descriptors self)
  calibration:  (platform-ops-calibration self)
  .descriptors: (lambda () (.@ self descriptors))
  .calibration: (lambda () (.@ self calibration))
  .validate:    (lambda (hw) (validate-platform-ops! self hw)))

(.def (UniversalMachine. self [])
  platform-id:     (.@ UniversalMachineSpec platform-id)
  adaptation-tier: (.@ UniversalMachineSpec adaptation-tier)
  hardware:        UnifiedAmxProfile.
  models:          UniversalModels.
  ops:             (.mix (.o ops: => (lambda (xs) (filter-hw-admissible-ops xs (.@ self hardware))))
                         UniversalOps.)
  op-limits:       (tile-op-limits-from-hardware (.@ self hardware))
  .validate:       (lambda () (validate-machine-profile! self))
  .resolve-model:  (lambda (arch) (resolve-models-catalog (.@ self models) arch))
  .solve-tile:     (lambda (op-kind dtype B N K (sxhalf? #t) (require-0ulp-body? #t))
                     (solve-machine-tile self op-kind dtype B N K sxhalf? require-0ulp-body?))
  .synthesize-op:  (lambda (spec-or-json) (synthesize-machine-op self spec-or-json))
  .explain:        (lambda () (explain-machine-profile self)))

(register-universal-machine-base! UniversalMachine.)
