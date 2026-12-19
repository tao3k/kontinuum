;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(emmu-kv +dram-residency)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export EmmuKvDramResidencyFeatureContract)

(def EmmuKvDramResidencyFeatureContract
  (make-feature-scope-contract
    'emmu-kv/dram-residency-feature
    'dram-residency
    'emmu-kv-dram-residency
    'reclaim-immune-dram-bank-residency-governor
    required-export-slot: 'governor))
