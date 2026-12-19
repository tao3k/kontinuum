;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/interval-pruner)
(export StdIntervalPrunerExports EnableStdIntervalPruner)

(def StdIntervalPrunerExports
  (.o (feature := 'interval-pruner)
      (implementation := 'outward-rounded-fp16-super32-interval-pruner)
      (prototype := IntervalBoundPruner.)
      (create := interval-pruner-create)
      (close! := interval-pruner-close!)
      (build-block! := interval-pruner-build-block!)
      (prune! := interval-pruner-prune!)))

(def (EnableStdIntervalPruner (inherited :~ object?))
  (.o (:: self inherited)
      (interval-pruner := StdIntervalPrunerExports)))
