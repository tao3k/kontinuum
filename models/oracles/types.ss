;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Models.Oracles`.
(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))
(export ModelsOraclesScopeType)

(define-type ModelsOraclesScopeType
  (force-object
    (.cc (Record oracle-rmsnorm-f32:          [ProcedureType]
                 oracle-swiglu-f32:           [ProcedureType]
                 oracle-softmax-f32:          [ProcedureType]
                 oracle-rope-neox-f32:        [ProcedureType]
                 oracle-rope-interleaved-f32: [ProcedureType]
                 oracle-f16-to-f32:           [ProcedureType]
                 oracle-f16-pack:             [ProcedureType]
                 oracle-fp8-e4m3-to-f32:      [ProcedureType]
                 oracle-fp8-e4m3-pack:        [ProcedureType])
         identity: 'models/oracles/scope
         sealed: #t)))
