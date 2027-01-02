;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Refinement for `+graph-diff-morphism` (Ceiling VII).

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../graph-diff-morphism.ss")

(export graph-diff-morphism-feature EnableGraphDiffMorphism)

(def %gdm-engine GraphDiffMorphismEngine.)

(.def graph-diff-morphism-feature
  feature: 'graph-diff-morphism
  implementation: 'confluent-still-slab-staged-graph-diff-morphism
  GraphDiffMorphismEngine.: %gdm-engine)

(def (EnableGraphDiffMorphism (inherited :~ object?))
  (.mix (.o graph-diff-morphism: graph-diff-morphism-feature)
        inherited))
