;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(residency +wave-arbiter)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export WaveArbiterFeatureContract)

(def WaveArbiterFeatureContract
  (make-feature-scope-contract
    'residency/wave-arbiter-feature
    'wave-arbiter
    'wave-residency-arbiter
    'epistemic-wave-residency-c4-arbiter
    required-export-slot: 'arbiter))
