;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native `:clan/poo/type` `Record` Scope Contract for `Runtime.substrate-bridge`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Exactly))

(export SubstrateBridgeScopeType)

(define-type (SubstrateBridgeProcedureType @ Type.)
  identity: 'substrate-bridge/procedure
  .element?: procedure?)

(define-type SubstrateBridgeScopeType
  (.cc (Record library: [(Exactly 'tao3k/kontinuum/runtime/substrate-bridge/interface)]
               active-substrate-caps: [SubstrateBridgeProcedureType]
               substrate-framework-boundary-admissible?: [SubstrateBridgeProcedureType])
       identity: 'substrate-bridge/scope))
