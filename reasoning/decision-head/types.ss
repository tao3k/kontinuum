;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Reasoning.DecisionHead`.
(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))
(export DecisionHeadScopeType)

(define-type DecisionHeadScopeType
  (force-object
    (.cc (Record decision-head-kind-valid?:        [ProcedureType]
                 decision-head-activation-valid?:  [ProcedureType]
                 decision-head-temperature-valid?: [ProcedureType]
                 decision-head-geometry-valid?:    [ProcedureType]
                 decision-head-discover:           [ProcedureType]
                 decision-head-load:               [ProcedureType]
                 decision-head-info:               [ProcedureType]
                 decision-head-prefix-cache-new:   [ProcedureType]
                 decision-head-handoff-stats:      [ProcedureType])
         identity: 'reasoning/decision-head/scope
         sealed: #t)))
