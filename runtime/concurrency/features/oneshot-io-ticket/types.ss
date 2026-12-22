;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Types for `(concurrency +oneshot-io-ticket)` (`48.03`).

(import (only-in :clan/poo/type define-type Record Exactly)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export OneshotIoTicketFeatureContract)

(define-type OneshotIoTicketFeatureContract
  (Record
    oneshot-io-ticket:
    [(Record feature:                           [(Exactly 'oneshot-io-ticket)]
             max-harvest-budget:                [(Exactly 32)]
             create-oneshot-io-ticket-bank:     [ProcedureType]
             oneshot-ticket-acquire!:           [ProcedureType]
             oneshot-ticket-complete!:          [ProcedureType]
             oneshot-ticket-cancel!:            [ProcedureType]
             oneshot-ticket-consume-status!:    [ProcedureType]
             oneshot-ticket-release!:           [ProcedureType]
             oneshot-ticket-suspend-with-prompt!: [ProcedureType]
             oneshot-ticket-harvest-batch!:     [ProcedureType])]))
