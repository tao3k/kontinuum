;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(residency +sparse-expert-residency)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export SparseExpertResidencyFeatureContract)

(def SparseExpertResidencyFeatureContract
  (make-feature-scope-contract
    'residency/sparse-expert-residency-feature
    'sparse-expert-residency
    'sparse-expert-residency
    'c4-micro-wave-sparse-expert-residency
    required-export-slot: 'governor))
