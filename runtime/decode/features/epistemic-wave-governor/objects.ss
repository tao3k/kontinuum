;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +epistemic-wave-governor)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/decode/epistemic-wave-governor)

(export DecodeEpistemicWaveGovernorExports
        EnableDecodeEpistemicWaveGovernor)

(def DecodeEpistemicWaveGovernorExports
  (.o (feature := 'decode-epistemic-wave-governor)
      (implementation := 'canonical-pareto-roofline-wave-governor)
      (library := 'tao3k/kontinuum/runtime/decode/features/epistemic-wave-governor/interface)
      (coordinator := EpistemicWaveGovernorCoordinator.)
      (contract := DecodeEpistemicWaveGovernorContract)
      (summary := epistemic-wave-governor-summary)
      (canonical-batch? := canonical-batch?)
      (floor-canonical-batch := floor-canonical-batch)
      (effective-batch-cap := effective-wave-batch-cap)
      (select-optimal-batch := select-optimal-canonical-batch)
      (create-governor := create-epistemic-wave-governor)
      (governor-closed? := epistemic-wave-governor-closed?)
      (governor-epoch := epistemic-wave-governor-epoch)
      (governor-select-batch! := epistemic-wave-governor-select-batch!)
      (governor-observe-wave! := epistemic-wave-governor-observe-wave!)
      (governor-begin-turn! := epistemic-wave-governor-begin-turn!)
      (governor-reset! := epistemic-wave-governor-reset!)
      (governor-close! := epistemic-wave-governor-close!)
      (governor-telemetry := epistemic-wave-governor-telemetry)
      (create-shape-memo := create-shape-plan-memo)
      (shape-memo-bump-rev! := shape-plan-memo-bump-rev!)
      (shape-memo-get-or-solve! := shape-plan-memo-get-or-solve!)
      (shape-memo-stats := shape-plan-memo-stats)))

(def (EnableDecodeEpistemicWaveGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-wave-governor := DecodeEpistemicWaveGovernorExports)))
