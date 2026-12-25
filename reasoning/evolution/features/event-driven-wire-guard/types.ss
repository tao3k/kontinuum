;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(evolution +event-driven-wire-guard)` (`REQ-DELC-70`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export EventDrivenWireGuardFeatureContract)

(def EventDrivenWireGuardFeatureContract
  (make-feature-scope-contract
    'evolution/event-driven-wire-guard-feature
    'event-driven-wire-guard
    'evolution-event-driven-wire-guard
    'event-latch-waiter-dedup-disconnect-and-cancellable-backoff
    required-export-slot: 'policy))
