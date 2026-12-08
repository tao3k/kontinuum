;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdIntervalPrunerFeatureContract)

(def StdIntervalPrunerFeatureContract
  (make-feature-scope-contract
    'std/algorithms/interval-pruner-feature
    'interval-pruner
    'interval-pruner
    'outward-rounded-fp16-super32-interval-pruner
    required-export-slot: 'prototype))
