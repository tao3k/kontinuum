;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(concurrency +event-latch)`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 EventLatchFeatureContract
                 EnableEventLatch))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEventLatch
  contract: EventLatchFeatureContract)
