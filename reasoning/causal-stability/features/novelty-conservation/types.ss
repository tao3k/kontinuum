;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(dynamical-stability +novelty-conservation)` (`ADS-3`).
;;; Open-world `N >= 1` stratum-extensible POO novelty conservation (ZERO hardcoded zone count).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(declare (block) (standard-bindings) (extended-bindings))

(export NoveltyConservationFeatureContract)

(def NoveltyConservationFeatureContract
  (make-feature-scope-contract
    'dynamical-stability/novelty-conservation-feature
    'novelty-conservation
    'dynamical-stability-novelty-conservation
    'open-world-stratified-poo-novelty-conservation
    required-export-slot: 'novelty-prototype))
