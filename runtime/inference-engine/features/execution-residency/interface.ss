;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(inference-engine +execution-residency)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" InferenceExecutionResidencyFeatureContract)
        (only-in "./objects.ss" EnableInferenceExecutionResidency))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableInferenceExecutionResidency
  contract: InferenceExecutionResidencyFeatureContract)
