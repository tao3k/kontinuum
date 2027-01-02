;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(concurrency +actor-continuation-lane)`.

(import (only-in :clan/poo/object .o object?)
        "./lane.ss")

(export ConcurrencyActorContinuationLaneExports
        EnableConcurrencyActorContinuationLane)

(def ConcurrencyActorContinuationLaneExports
  (.o (feature := 'concurrency-actor-continuation-lane)
      (implementation := 'concurrency-delimited-continuation-actor-lane)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/interface)
      (actor-continuation-lane-iface := (make-actor-continuation-lane-iface))
      (create-kont-actor-scheduler := create-kont-actor-scheduler)
      (run-actor! := actor-exec-run-actor!)
      (resume-actor! := actor-exec-resume-actor!)
      (abort-actor! := actor-exec-abort-actor!)
      (continuation-metrics := actor-exec-continuation-metrics-alist)))

(def (EnableConcurrencyActorContinuationLane (inherited :~ object?))
  (.o (:: self inherited)
      (actor-continuation-lane := ConcurrencyActorContinuationLaneExports)))
