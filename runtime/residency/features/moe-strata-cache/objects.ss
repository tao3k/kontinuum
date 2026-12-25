;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +moe-strata-cache)`.

(import (only-in :clan/poo/object .o object?)
        "./cache.ss")

(export ResidencyMoeStrataCacheExports
        EnableResidencyMoeStrataCache)

(def ResidencyMoeStrataCacheExports
  (.o (feature := 'residency-moe-strata-cache)
      (implementation := 'residency-lookahead-moe-strata-cache)
      (library := 'tao3k/kontinuum/runtime/residency/features/moe-strata-cache/interface)
      (moe-strata-cache-iface := (make-moe-strata-cache-iface))
      (strata-pack-word := strata-pack-word)
      (strata-word-tier := strata-word-tier)
      (strata-word-pins := strata-word-pins)
      (strata-word-epoch := strata-word-epoch)
      (moe-strata-current-epoch := moe-strata-current-epoch)
      (moe-strata-prefetch-suppressions := moe-strata-prefetch-suppressions)
      (install-moe-strata-cache! := install-moe-strata-cache!)
      (moe-strata-wave-step! := moe-strata-wave-step!)
      (shutdown-moe-strata-cache! := shutdown-moe-strata-cache!)
      (moe-strata-begin-wave! := moe-strata-begin-wave!)
      (moe-strata-end-wave! := moe-strata-end-wave!)
      (moe-strata-reclaim-idle! := moe-strata-reclaim-idle!)
      (moe-strata-telemetry := moe-strata-telemetry)))

(def (EnableResidencyMoeStrataCache (inherited :~ object?))
  (.o (:: self inherited)
      (moe-strata-cache := ResidencyMoeStrataCacheExports)))
