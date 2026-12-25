;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(residency +execution-residency)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ExecutionResidencyFeatureContract)

(def ExecutionResidencyFeatureContract
  (make-feature-scope-contract
    'residency/execution-residency-feature
    'execution-residency
    'execution-residency-governor
    'multi-platform-execution-residency-governor
    required-export-slot: 'governor))
