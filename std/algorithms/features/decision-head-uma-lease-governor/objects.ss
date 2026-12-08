;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Std.Algorithms` Feature (`+decision-head-uma-lease-governor`).

(import :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor
        "types.ss")

(export
  +decision-head-uma-lease-feature-id+
  DecisionHeadUmaLeaseSlab.
  DecisionHeadUmaLeaseEngine.
  uma-lease-create
  decision-head-uma-lease?
  uma-lease-try-acquire!
  uma-lease-verify-resident!
  uma-lease-release!
  uma-lease-check-prefix-anchor!
  uma-lease-record-prefix-seed!
  uma-lease-safe?
  uma-lease-telemetry)
