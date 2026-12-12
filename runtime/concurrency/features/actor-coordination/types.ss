;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(concurrency +actor-coordination)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ConcurrencyActorCoordinationFeatureContract)

(def ConcurrencyActorCoordinationFeatureContract
  (make-feature-scope-contract
    'concurrency/actor-coordination-feature
    'actor-coordination
    'concurrency-single-authority-actor-coordination
    'concurrency-native-sync-actor-coordination
    required-export-slot: 'actor-coordinator))
