;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Refinement for `+epistemic-state-algebra`.

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../epistemic-state-algebra.ss")

(export epistemic-state-algebra-feature EnableEpistemicStateAlgebra)

(def %esa-engine EpistemicStateAlgebraEngine.)

(.def epistemic-state-algebra-feature
  feature: 'epistemic-state-algebra
  implementation: 'still-slab-superposition-jtms-and-right-affine-algebra
  EpistemicStateAlgebraEngine.: %esa-engine)

(def (EnableEpistemicStateAlgebra (inherited :~ object?))
  (.mix (.o epistemic-state-algebra: epistemic-state-algebra-feature)
        inherited))
