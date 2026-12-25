;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `Runtime.InferenceContext` `+structural-context-feed`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" StructuralContextFeedFeatureContract)
        (only-in "./objects.ss" EnableStructuralContextFeed))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableStructuralContextFeed
  contract: StructuralContextFeedFeatureContract)
