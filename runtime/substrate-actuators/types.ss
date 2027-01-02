;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native `:clan/poo/type` `Record` Scope Contract for `Runtime.substrate-actuators`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Exactly))

(export SubstrateActuatorsScopeType)

(define-type (SubstrateActuatorsProcedureType @ Type.)
  identity: 'substrate-actuators/procedure
  .element?: procedure?)

(define-type SubstrateActuatorsScopeType
  (.cc (Record library: [(Exactly 'tao3k/kontinuum/runtime/substrate-actuators/interface)]
               active-substrate-caps: [SubstrateActuatorsProcedureType]
               substrate-framework-boundary-admissible?: [SubstrateActuatorsProcedureType])
       identity: 'substrate-actuators/scope))
