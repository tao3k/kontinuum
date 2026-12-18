;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(dynamical-stability +scoped-endorser)` (`ADS-6`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(declare (block) (standard-bindings) (extended-bindings))

(export ScopedEndorserFeatureContract)

(def ScopedEndorserFeatureContract
  (make-feature-scope-contract
    'dynamical-stability/scoped-endorser-feature
    'scoped-endorser
    'dynamical-stability-scoped-endorser
    'domain-scoped-proposer-neq-endorser-separation
    required-export-slot: 'endorser-prototype))
