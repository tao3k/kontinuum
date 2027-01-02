;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Contract for `Runtime.InferenceContext` (`+pyramidal-index`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export PyramidalIndexFeatureContract
        InferenceContextFeatureContract)

(def PyramidalIndexFeatureContract
  (make-feature-scope-contract
    'inference-context/pyramidal-index-feature
    'pyramidal-index
    'pyramidal-index
    'model-blind-silicon-pyramidal-index
    required-export-slot: 'pyramidal-index))

(def InferenceContextFeatureContract PyramidalIndexFeatureContract)
