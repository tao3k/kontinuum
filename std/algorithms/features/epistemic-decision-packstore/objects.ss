;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Std.Algorithms` Feature (`+epistemic-decision-packstore`).

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../epistemic-decision-packstore.ss")

(export epistemic-decision-packstore-feature EnableEpistemicDecisionPackStore)

(.def epistemic-decision-packstore-feature
  feature: 'epistemic-decision-packstore
  implementation: 'alternating-dual-superblock-decision-collapse-packstore
  (EpistemicDecisionPackStore. := EpistemicDecisionPackStore.))

(def (EnableEpistemicDecisionPackStore (inherited :~ object?))
  (.mix (.o epistemic-decision-packstore: epistemic-decision-packstore-feature)
        inherited))
