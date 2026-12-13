;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compatibility SSOT facade for `runtime/concurrency/features/event-latch/types.ss`.
;;; Canonical Tier-1 implementation lives in `:tao3k/kontinuum/std/ops/event-latch-ops`.

(import :tao3k/kontinuum/std/ops/event-latch-ops)

(export
  (struct-out event-latch)
  EventLatchFeatureContract)
