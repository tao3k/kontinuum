;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(inference-engine +execution-residency)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export InferenceExecutionResidencyFeatureContract)

(def InferenceExecutionResidencyFeatureContract
  (make-feature-scope-contract
    'inference-engine/execution-residency-feature
    'execution-residency
    'inference-engine-execution-residency
    'multi-platform-inference-residency-governor
    required-export-slot: 'governor))
