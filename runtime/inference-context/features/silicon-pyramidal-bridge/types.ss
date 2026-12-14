;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Contract for `Runtime.InferenceContext` (`+silicon-pyramidal-bridge`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export InferenceContextFeatureContract)

(def InferenceContextFeatureContract
  (make-feature-scope-contract
    'inference-context/silicon-pyramidal-bridge-feature
    'silicon-pyramidal-bridge
    'silicon-pyramidal-bridge
    'model-blind-metal-silicon-pyramidal-bridge
    required-export-slot: 'system))
