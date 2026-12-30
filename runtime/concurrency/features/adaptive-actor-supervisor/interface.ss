;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature interface for `(concurrency +adaptive-actor-supervisor)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss")
        (import: "./objects.ss"))

(.def Feature
  requires: '(concurrency/adaptive-actor-plan concurrency/actor-dispatch-pool)
  implied-modules: '()
  refine: EnableConcurrencyAdaptiveActorSupervisor
  contract: ConcurrencyAdaptiveActorSupervisorFeatureContract)
