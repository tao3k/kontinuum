;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../epistemic-decision-collapse.ss")

(export epistemic-decision-collapse-feature EnableEpistemicDecisionCollapse)

(.def epistemic-decision-collapse-feature
  feature: 'epistemic-decision-collapse
  implementation: 'bitemporal-cone-tagged-decision-collapse-slab
  (EpistemicDecisionCollapseEngine. := EpistemicDecisionCollapseEngine.))

(def (EnableEpistemicDecisionCollapse (inherited :~ object?))
  (.mix (.o epistemic-decision-collapse: epistemic-decision-collapse-feature)
        inherited))
