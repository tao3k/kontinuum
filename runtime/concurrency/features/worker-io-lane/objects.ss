;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(concurrency +worker-io-lane)`.

(import (only-in :clan/poo/object .o object?)
        "./lane.ss")

(export ConcurrencyWorkerIoLaneExports
        EnableConcurrencyWorkerIoLane)

(def ConcurrencyWorkerIoLaneExports
  (.o (feature := 'concurrency-worker-io-lane)
      (implementation := 'concurrency-actor-worker-io-lane)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/interface)
      (worker-io-lane-iface := (make-worker-io-lane-iface))
      (io-lane-register-handler! := io-lane-register-handler!)
      (io-lane-start! := io-lane-start!)
      (io-lane-channel := io-lane-channel)
      (io-lane-submit! := io-lane-submit!)
      (io-lane-shutdown! := io-lane-shutdown!)
      (io-lane-reset! := io-lane-reset!)
      (io-lane-active-count := io-lane-active-count)
      (io-lane-submitted-count := io-lane-submitted-count)
      (io-lane-completed-count := io-lane-completed-count)
      (io-lane-error-count := io-lane-error-count)
      (io-lane-rejected-count := io-lane-rejected-count)
      (io-lane-closing? := io-lane-closing?)
      (io-lane-submit-in-flight-count := io-lane-submit-in-flight-count)
      (io-lane-telemetry-entries := io-lane-telemetry-entries)))

(def (EnableConcurrencyWorkerIoLane (inherited :~ object?))
  (.o (:: self inherited)
      (worker-io-lane := ConcurrencyWorkerIoLaneExports)))
