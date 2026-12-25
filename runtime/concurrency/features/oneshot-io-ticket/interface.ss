;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(concurrency +oneshot-io-ticket)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" OneshotIoTicketFeatureContract)
        (only-in "./objects.ss" EnableOneshotIoTicket))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableOneshotIoTicket
  contract: OneshotIoTicketFeatureContract)
