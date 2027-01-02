;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Gerbil-POO Scope Contract for `Server.Wire` (`server/wire/types.ss`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Object)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export WireScopeType)

(define-type WireScopeType
  (.cc (Record WireProto.:            [Object]
                 WireWithFeatures.:     [Object]
                 wire-plane-admissible?: [ProcedureType]
                 wire-enabled-features: [ProcedureType]
                 wire-feature-enabled?: [ProcedureType])
         identity: 'server/wire/scope))
