;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(thread-scheduler +actor-worker-pool)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ThreadSchedulerActorPoolFeatureContract)

(def ThreadSchedulerActorPoolFeatureContract
  (make-feature-scope-contract
    'thread-scheduler/actor-worker-pool-feature
    'actor-worker-pool
    'thread-scheduler-single-authority-actor-worker-pool
    'thread-scheduler-borrow-fenced-actor-worker-pool
    required-export-slot: 'worker-pool-coordinator))
