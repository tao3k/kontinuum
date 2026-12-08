;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Std.Algorithms` Feature (`+decision-head-uma-lease-governor`).

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../decision-head-uma-lease-governor.ss")

(export decision-head-uma-lease-feature EnableDecisionHeadUmaLease)

(.def decision-head-uma-lease-feature
  feature: 'decision-head-uma-lease-governor
  implementation: 'exclusive-metal-uma-lease-and-prefix-anchor-governor
  (DecisionHeadUmaLeaseEngine. := DecisionHeadUmaLeaseEngine.))

(def (EnableDecisionHeadUmaLease (inherited :~ object?))
  (.mix (.o decision-head-uma-lease-governor: decision-head-uma-lease-feature)
        inherited))
