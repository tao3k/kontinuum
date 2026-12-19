;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(dynamical-stability +speculative-loop-veto)` (`ADS-7`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(declare (block) (standard-bindings) (extended-bindings))

(export SpeculativeLoopVetoFeatureContract)

(def SpeculativeLoopVetoFeatureContract
  (make-feature-scope-contract
    'dynamical-stability/speculative-loop-veto-feature
    'speculative-loop-veto
    'dynamical-stability-speculative-loop-veto
    'poo-decorated-antiloop-suffix-drafter-and-causal-truncation
    required-export-slot: 'veto-prototype))
