;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Feature refinement object for `(residency +idwr-natural-fork)`.

(import (only-in :clan/poo/object .o object?)
        (only-in "./natural-fork.ss" slot-natural-fork-preload-async! slot-natural-fork-maybe-preload-quiescent! slot-natural-fork-ensure-pool! slot-natural-fork-release-pool! slot-natural-fork-try-trigger-a! slot-natural-fork-exec-trigger-b! slot-natural-fork-summary-vec))

(export IdwrNaturalForkExports
        EnableIdwrNaturalFork)

(def IdwrNaturalForkExports
  (.o (feature := 'residency-idwr-natural-fork)
      (implementation := 'residency-idwr-natural-fork-speculation-and-pruning)
      (library := 'tao3k/kontinuum/runtime/residency/features/idwr-natural-fork/interface)
      (preload-async! := slot-natural-fork-preload-async!)
      (maybe-preload-quiescent! := slot-natural-fork-maybe-preload-quiescent!)
      (ensure-pool! := slot-natural-fork-ensure-pool!)
      (release-pool! := slot-natural-fork-release-pool!)
      (try-trigger-a! := slot-natural-fork-try-trigger-a!)
      (exec-trigger-b! := slot-natural-fork-exec-trigger-b!)
      (summary-vec := slot-natural-fork-summary-vec)))

(def (EnableIdwrNaturalFork (inherited :~ object?))
  (.o (:: self inherited)
      (idwr-natural-fork := IdwrNaturalForkExports)))
