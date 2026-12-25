;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(decode +geometric-wave-horizon)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export DecodeGeometricWaveHorizonFeatureContract)

(def DecodeGeometricWaveHorizonFeatureContract
  (make-feature-scope-contract
    'decode/geometric-wave-horizon-feature
    'geometric-wave-horizon
    'decode-geometric-wave-horizon
    'single-authority-geometric-wave-horizon
    required-export-slot: 'coordinator))
