;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdSphericalConeGumbelFeatureContract)

(def StdSphericalConeGumbelFeatureContract
  (make-feature-scope-contract
    'std/algorithms/spherical-cone-gumbel-feature
    'spherical-cone-gumbel
    'spherical-cone-gumbel-pruning
    'cauchy-schwarz-spherical-cone-max-stable-gumbel-astar
    required-export-slot: 'prototype))
