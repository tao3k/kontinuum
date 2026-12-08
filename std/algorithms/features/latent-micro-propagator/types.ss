;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdLatentMicroPropagatorFeatureContract)

(def StdLatentMicroPropagatorFeatureContract
  (make-feature-scope-contract
    'std/algorithms/latent-micro-propagator-feature
    'latent-micro-propagator
    'latent-micro-propagator
    'embedding-free-rls-bigram-propagator-with-persistent-actor-overlap
    required-export-slot: 'prototype))
