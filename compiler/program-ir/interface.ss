;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Stateless Compiler Interface for `Compiler.ProgramIr`.
(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "core.ss" core.))
(export ProgramIr
        (import: "types.ss")
        (import: "objects.ss"))

(.def ProgramIr
  identity: 'program-ir
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.program-ir)
  core:
  (.o admissions: (.o)
      scope-contract: ProgramIrScopeType
      exports:
      (.o validate-verifier-obj:            core.validate-verifier-obj
          validate-inference-program-obj:   core.validate-inference-program-obj
          validate-rlvr-rollout-obj:        core.validate-rlvr-rollout-obj
          parse-verifier-spec:              core.parse-verifier-spec
          parse-inference-program-spec:     core.parse-inference-program-spec
          parse-rlvr-rollout->program-spec: core.parse-rlvr-rollout->program-spec
          program-budget-admit-step?:       core.program-budget-admit-step?
          branch-rollback-valid?:           core.branch-rollback-valid?
          rollout-receipt-valid?:           core.rollout-receipt-valid?
          verify-candidate-builtin:         core.verify-candidate-builtin))
  features: (.o))
