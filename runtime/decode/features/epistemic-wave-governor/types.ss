;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(decode +epistemic-wave-governor)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export DecodeEpistemicWaveGovernorFeatureContract)

(def DecodeEpistemicWaveGovernorFeatureContract
  (make-feature-scope-contract
    'decode/epistemic-wave-governor-feature
    'epistemic-wave-governor
    'decode-epistemic-wave-governor
    'canonical-pareto-roofline-wave-governor
    required-export-slot: 'coordinator))
