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
  AppleSiliconProMachine.)

(def AppleSiliconProMachineSpec
  (let ((spec (json-proto MachineProfileSpecContract "./specs/apple-silicon-pro-machine.json")))
    (force-object spec)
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
