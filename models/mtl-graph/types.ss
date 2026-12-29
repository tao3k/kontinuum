;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Models.MtlGraph`.
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Object)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))
(export MtlGraphScopeType)

(define-type MtlGraphScopeType
  (.cc (Record MtlGraphEngineProto.:             [Object]
                 MtlGraphWithMcone.:               [Object]
                 MtlGraphSessionProto.:            [Object]
                 mtl-graph-engine-admissible?:     [ProcedureType]
                 mtl-graph-engine-capabilities:    [ProcedureType]
                 mtl-graph-session-admitted?:      [ProcedureType]
                 unwrap-mtl-graph-session:         [ProcedureType]
                 wrap-mtl-graph-poo-session:       [ProcedureType]
                 open-mtl-graph-poo-session:       [ProcedureType]
                 register-model-arch!:             [ProcedureType]
                 register-model-proto!:            [ProcedureType]
                 register-model-json-file!:        [ProcedureType]
                 registered-model-arches:          [ProcedureType]
                 open-model-session:               [ProcedureType]
                 open-model-session-for-platform:  [ProcedureType]
                 model-session-close!:             [ProcedureType]
                 model-session-reset!:             [ProcedureType]
                 model-session-begin-chat!:        [ProcedureType]
                 model-session-next-piece!:        [ProcedureType])
         identity: 'models/mtl-graph/scope))
