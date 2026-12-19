;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `+graph-diff-morphism`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" GraphDiffMorphismFeatureScopeType)
        (only-in "./objects.ss" EnableGraphDiffMorphism))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableGraphDiffMorphism
  contract: GraphDiffMorphismFeatureScopeType)
