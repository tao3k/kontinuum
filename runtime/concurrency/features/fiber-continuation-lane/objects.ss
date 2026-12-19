;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(concurrency +fiber-continuation-lane)`.

(import (only-in :clan/poo/object .o object?)
        "./lane.ss")

(export ConcurrencyFiberContinuationLaneExports
        EnableConcurrencyFiberContinuationLane)

(def ConcurrencyFiberContinuationLaneExports
  (.o (feature := 'concurrency-fiber-continuation-lane)
      (implementation := 'concurrency-delimited-continuation-actor-lane)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/fiber-continuation-lane/interface)
      (fiber-continuation-lane-iface := (make-fiber-continuation-lane-iface))
      (create-kont-fiber-scheduler := create-kont-fiber-scheduler)
      (run-fiber! := actor-exec-run-fiber!)
      (resume-fiber! := actor-exec-resume-fiber!)
      (abort-fiber! := actor-exec-abort-fiber!)
      (continuation-metrics := actor-exec-continuation-metrics-alist)))

(def (EnableConcurrencyFiberContinuationLane (inherited :~ object?))
  (.o (:: self inherited)
      (fiber-continuation-lane := ConcurrencyFiberContinuationLaneExports)))
