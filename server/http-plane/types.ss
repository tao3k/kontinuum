;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Gerbil-POO Scope Contract for `Server.HttpPlane`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Object)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export HttpPlaneScopeType)

(define-type HttpPlaneScopeType
  (.cc (Record HttpPlaneProto.:             [Object]
                 HttpPlaneWithFeatures.:      [Object]
                 http-plane-admissible?:      [ProcedureType]
                 http-plane-enabled-features: [ProcedureType]
                 http-plane-feature-enabled?: [ProcedureType])
         identity: 'server/http-plane/scope))
