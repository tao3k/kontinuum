;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Interface for `Std.Algorithms` Feature (`+decision-head-uma-lease-governor`).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" DecisionHeadUmaLeaseFeatureScopeType)
        (only-in "./objects.ss" EnableDecisionHeadUmaLease))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableDecisionHeadUmaLease
  contract: DecisionHeadUmaLeaseFeatureScopeType)
