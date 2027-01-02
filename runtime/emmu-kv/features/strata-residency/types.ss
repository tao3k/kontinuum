;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(emmu-kv +strata-residency)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export EmmuKvStrataResidencyFeatureContract)

(def EmmuKvStrataResidencyFeatureContract
  (make-feature-scope-contract
    'emmu-kv/strata-residency-feature
    'strata-residency
    'emmu-kv-single-authority-strata-residency
    'emmu-kv-three-tier-moe-strata-and-overclock-residency
    required-export-slot: 'strata-engine))
