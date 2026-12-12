;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(inference-engine +execution-policy)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" InferenceExecutionPolicyFeatureContract)
        (only-in "./objects.ss" EnableInferenceExecutionPolicy))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableInferenceExecutionPolicy
  contract: InferenceExecutionPolicyFeatureContract)
