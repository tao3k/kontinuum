;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Types for `(actor-protocol +staging-transport)` (`48.02`, `48.05`, `48.06`, `48.07`).

(import (only-in :clan/poo/type define-type Record Exactly)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export StagingTransportFeatureContract)

(define-type StagingTransportFeatureContract
  (Record
    staging-transport:
    [(Record feature:                             [(Exactly 'staging-transport)]
             max-uc-qps:                          [(Exactly 10)]
             law3-risk-cap-mnats:                 [(Exactly 105)]
             create-staging-transport-endpoint:   [ProcedureType]
             close-staging-transport-endpoint!:   [ProcedureType]
             staging-transport-send-capsule!:     [ProcedureType]
             staging-transport-admit-rx-frame!:   [ProcedureType]
             staging-transport-publish-sigma-cut!: [ProcedureType]
             staging-transport-recover-sigma-cut: [ProcedureType]
             staging-transport-harvest-quantum!:  [ProcedureType]
             staging-transport-stats:             [ProcedureType])]))
