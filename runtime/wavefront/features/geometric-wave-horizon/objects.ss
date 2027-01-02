;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +geometric-wave-horizon)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/wavefront/geometric-wave-horizon)

(export DecodeGeometricWaveHorizonExports
        EnableDecodeGeometricWaveHorizon)

(def DecodeGeometricWaveHorizonExports
  (.o (feature := 'decode-geometric-wave-horizon)
      (implementation := 'single-authority-geometric-wave-horizon)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/geometric-wave-horizon/interface)
      (coordinator := GeometricWaveHorizonCoordinator.)
      (contract := DecodeGeometricWaveHorizonContract)
      (summary := geometric-wave-horizon-summary)
      (expected-geometric-tokens-bp := expected-geometric-tokens-bp)
      (observe-geometric-survival-bp := observe-geometric-survival-bp)
      (match-depth->confidence-bp := match-depth->confidence-bp)
      (fuse-survival-confidence-bp := fuse-survival-confidence-bp)
      (geometric-yield-beats? := geometric-yield-beats?)
      (select-geometric-optimal-batch := select-geometric-optimal-batch)
      (prefill-chunk-cost-us := prefill-chunk-cost-us)
      (plan-optimal-prefill-chunks := plan-optimal-prefill-chunks)
      (prefill-partition-cost-us := prefill-partition-cost-us)
      (tgs-per-core-estimate := tgs-per-core-estimate)
      (dual-weight-occupancy-penalty-bp := dual-weight-occupancy-penalty-bp)
      (create-dyadic-prewarm-coordinator := create-dyadic-prewarm-coordinator)
      (dyadic-prewarm-run! := dyadic-prewarm-run!)
      (dyadic-prewarm-bump-policy-rev! := dyadic-prewarm-bump-policy-rev!)
      (dyadic-prewarm-close! := dyadic-prewarm-close!)
      (dyadic-prewarm-stats := dyadic-prewarm-stats)))

(def (EnableDecodeGeometricWaveHorizon (inherited :~ object?))
  (.o (:: self inherited)
      (geometric-wave-horizon := DecodeGeometricWaveHorizonExports)))
