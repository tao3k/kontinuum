;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(concurrency +actor-executor)`.

(import (only-in :clan/poo/object .o object?)
        "./executor.ss")

(export ConcurrencyActorExecutorExports
        EnableConcurrencyActorExecutor)

(def ConcurrencyActorExecutorExports
  (.o (feature := 'concurrency-actor-executor)
      (implementation := 'concurrency-three-lane-actor-executor)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/actor-executor/interface)
      (actor-executor-iface := (make-actor-executor-iface))
      (engine := ComputePlaneExecutorEngine.)
      (install-policy! := actor-exec-install-policy!)
      (parallel-range! := actor-exec-parallel-range!)
      (io-submit! := actor-exec-io-submit!)
      (metrics := actor-exec-metrics)
      (shutdown! := actor-exec-shutdown!)))

(def (EnableConcurrencyActorExecutor (inherited :~ object?))
  (.o (:: self inherited)
      (actor-executor := ConcurrencyActorExecutorExports)))
