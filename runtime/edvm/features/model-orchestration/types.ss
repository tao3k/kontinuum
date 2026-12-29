;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/features/model-orchestration/types
;;; Yuanxu Feature Contract for `(edvm +model-orchestration)`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export EdvmModelOrchestrationFeatureContract FeatureContract)

(def EdvmModelOrchestrationFeatureContract
  (make-feature-scope-contract
    'edvm/model-orchestration-feature
    'model-orchestration
    'edvm-model-orchestration
    'edvm-beyond-transformer-model-orchestration))

(def FeatureContract EdvmModelOrchestrationFeatureContract)
