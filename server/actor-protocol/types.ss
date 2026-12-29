;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Gerbil-POO Scope Contract for `Server.ActorProtocol`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Object)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export ActorProtocolScopeType)

(define-type ActorProtocolScopeType
  (.cc (Record ActorProtocolProto.:             [Object]
                 ActorProtocolWithFeatures.:      [Object]
                 actor-protocol-admissible?:      [ProcedureType]
                 actor-protocol-enabled-features: [ProcedureType]
                 actor-protocol-feature-enabled?: [ProcedureType])
         identity: 'server/actor-protocol/scope))
