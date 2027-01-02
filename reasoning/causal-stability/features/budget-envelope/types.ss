;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(dynamical-stability +budget-envelope)` (`ADS-1`, `ADS-8`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(declare (block) (standard-bindings) (extended-bindings))

(export BudgetEnvelopeFeatureContract)

(def BudgetEnvelopeFeatureContract
  (make-feature-scope-contract
    'dynamical-stability/budget-envelope-feature
    'budget-envelope
    'dynamical-stability-budget-envelope
    'fail-closed-dimensionless-ads8-budget-lattice
    required-export-slot: 'budget-prototype))
