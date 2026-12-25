;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdShermanMorrisonRlsFeatureContract)

(def StdShermanMorrisonRlsFeatureContract
  (make-feature-scope-contract
    'std/algorithms/sherman-morrison-rls-feature
    'sherman-morrison-rls
    'sherman-morrison-rls-projector
    'rank-one-sherman-morrison-forgetting-rls
    required-export-slot: 'prototype))
