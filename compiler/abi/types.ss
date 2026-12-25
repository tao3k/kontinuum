;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Compiler.Abi`.
(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))
(export CompilerAbiScopeType)

(define-type CompilerAbiScopeType
  (force-object
    (.cc (Record dag-flag-specs-valid?:        [ProcedureType]
                 model-prop-ffi-specs-valid?:  [ProcedureType]
                 spec-limit-specs-valid?:      [ProcedureType]
                 dtype-capability-specs-valid?: [ProcedureType]
                 lookup-dag-flag-spec:         [ProcedureType]
                 lookup-spec-limit:            [ProcedureType]
                 lookup-dtype-capability-spec: [ProcedureType]
                 c-header->c-tree:             [ProcedureType]
                 render-c-ast:                 [ProcedureType])
         identity: 'compiler/abi/scope
         sealed: #t)))
