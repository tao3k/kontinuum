;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Compiler.ProgramIr`.
(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))
(export ProgramIrScopeType)

(define-type ProgramIrScopeType
  (force-object
    (.cc (Record validate-verifier-obj:            [ProcedureType]
                 validate-inference-program-obj:   [ProcedureType]
                 validate-rlvr-rollout-obj:        [ProcedureType]
                 parse-verifier-spec:              [ProcedureType]
                 parse-inference-program-spec:     [ProcedureType]
                 parse-rlvr-rollout->program-spec: [ProcedureType]
                 program-budget-admit-step?:       [ProcedureType]
                 branch-rollback-valid?:           [ProcedureType]
                 rollout-receipt-valid?:           [ProcedureType]
                 verify-candidate-builtin:         [ProcedureType])
         identity: 'compiler/program-ir/scope
         sealed: #t)))
