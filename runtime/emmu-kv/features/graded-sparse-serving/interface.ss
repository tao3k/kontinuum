;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +graded-sparse-serving)` (ADR-0115).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuGradedSparseServingFeatureContract)
        (only-in "./objects.ss" EnableEmmuGradedSparseServing))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuGradedSparseServing
  contract: EmmuGradedSparseServingFeatureContract)
