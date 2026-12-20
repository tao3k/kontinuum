;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Contract for Yuanxu feature `(residency +silence-warm)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ResidencySilenceWarmFeatureContract)

(def ResidencySilenceWarmFeatureContract
  (make-feature-scope-contract
    'residency/silence-warm-feature
    'silence-warm
    'residency-silence-warm
    'residency-srfi230-preemptible-single-flight-silence-warm))
