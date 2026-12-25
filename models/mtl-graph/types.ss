;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Models.MtlGraph`.
(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))
(export MtlGraphScopeType)

(define-type MtlGraphScopeType
  (force-object
    (.cc (Record register-model-arch!:             [ProcedureType]
                 register-model-proto!:            [ProcedureType]
                 register-model-json-file!:        [ProcedureType]
                 registered-model-arches:          [ProcedureType]
                 open-model-session:               [ProcedureType]
                 open-model-session-for-platform:  [ProcedureType]
                 model-session-close!:             [ProcedureType]
                 model-session-reset!:             [ProcedureType]
                 model-session-begin-chat!:        [ProcedureType]
                 model-session-next-piece!:        [ProcedureType])
         identity: 'models/mtl-graph/scope
         sealed: #t)))
