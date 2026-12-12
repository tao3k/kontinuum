;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdLineagePoolFeatureContract)

(def StdLineagePoolFeatureContract
  (make-feature-scope-contract
    'std/algorithms/lineage-pool-feature
    'lineage-pool
    'lineage-pool
    'ascent-calibrated-zero-ffi-lineage-pool-drafter
    required-export-slot: 'prototype))
