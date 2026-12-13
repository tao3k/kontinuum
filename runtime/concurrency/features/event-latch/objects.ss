;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compatibility SSOT facade for `runtime/concurrency/features/event-latch/objects.ss`.
;;; Canonical Tier-1 implementation lives in `:tao3k/kontinuum/std/ops/event-latch-ops`.

(import :tao3k/kontinuum/std/ops/event-latch-ops)

(export
  create-event-latch
  event-latch-epoch
  event-latch-closed?
  event-latch-stats
  event-latch-signal!
  event-latch-close!
  event-latch-wait-since!
  event-latch-wait-predicate!
  event-latch-wait-timeout!
  latch-notify!
  latch-shutdown!
  latch-await-epoch!
  EventLatchCoordinator.
  EnableEventLatch)
