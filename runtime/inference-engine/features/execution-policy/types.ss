;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(inference-engine +execution-policy)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export InferenceExecutionPolicyFeatureContract)

(def InferenceExecutionPolicyFeatureContract
  (make-feature-scope-contract
    'inference-engine/execution-policy-feature
    'execution-policy
    'inference-engine-single-authority-execution-policy
    'inference-engine-native-sync-execution-policy
    required-export-slot: 'execution-coordinator))
