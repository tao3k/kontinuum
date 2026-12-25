;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Contract for `Runtime.InferenceContext` (`+graphar-sediment`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export GraphArSedimentFeatureContract)

(def GraphArSedimentFeatureContract
  (make-feature-scope-contract
    'inference-context/graphar-sediment-feature
    'graphar-sediment
    'graphar-sediment
    'mrr-graphar-merkle-delta-sediment-and-emmu-disk-accelerator
    required-export-slot: 'sediment))
