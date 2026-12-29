;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Gerbil-POO Scope Contract for `Server.SchedulerPlane`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Object)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export SchedulerPlaneScopeType)

(define-type SchedulerPlaneScopeType
  (.cc (Record SchedulerPlaneProto.:             [Object]
                 SchedulerPlaneWithFeatures.:      [Object]
                 scheduler-plane-admissible?:      [ProcedureType]
                 scheduler-plane-enabled-features: [ProcedureType]
                 scheduler-plane-feature-enabled?: [ProcedureType])
         identity: 'server/scheduler-plane/scope))
