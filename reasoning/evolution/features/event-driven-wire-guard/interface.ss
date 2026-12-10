;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(evolution +event-driven-wire-guard)` (`REQ-DELC-70`).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EventDrivenWireGuardFeatureContract)
        (only-in "./objects.ss" EnableEventDrivenWireGuard))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEventDrivenWireGuard
  contract: EventDrivenWireGuardFeatureContract)
