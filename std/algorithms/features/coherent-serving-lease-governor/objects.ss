;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Std.Algorithms` Feature #29 (`+coherent-serving-lease-governor`).

(import :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        "types.ss")

(export
  +coherent-serving-lease-feature-id+
  CoherentServingLeaseSlab.
  CoherentServingLeaseEngine.
  coherent-lease-create
  coherent-lease?
  coherent-lease-policy-epoch
  coherent-lease-active-thinking?
  coherent-lease-apply-config!
  coherent-lease-check-install!
  coherent-lease-check-serve!
  coherent-lease-safe?
  coherent-lease-telemetry)
