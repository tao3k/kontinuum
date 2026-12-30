;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature interface for `(concurrency +worker-io-lane)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss")
        (import: "./objects.ss"))

(.def Feature
  requires: '(concurrency/adaptive-actor-supervisor)
  implied-modules: '()
  refine: EnableConcurrencyWorkerIoLane
  contract: ConcurrencyWorkerIoLaneFeatureContract)
