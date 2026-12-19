;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(dynamical-stability +phase-governor)` (`ADS-2`, `ADS-4`, `ADS-5`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(declare (block) (standard-bindings) (extended-bindings))

(export PhaseGovernorFeatureContract)

(def PhaseGovernorFeatureContract
  (make-feature-scope-contract
    'dynamical-stability/phase-governor-feature
    'phase-governor
    'dynamical-stability-phase-governor
    'centered-recurrence-two-tier-well-founded-governor
    required-export-slot: 'governor-prototype))
