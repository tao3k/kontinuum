;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Std.Algorithms` Feature (`+epistemic-sync-governor`).

(import (only-in :clan/poo/object .def .o .mix)
        "../../epistemic-sync-governor.ss")

(export
  epistemic-sync-governor-feature
  EnableEpistemicSyncGovernor)

(.def epistemic-sync-governor-feature
  feature: 'epistemic-sync-governor
  implementation: 'native-actor-sync-governed-std-epistemic-plane
  engine: EpistemicSyncGovernorCoordinator.)

(def (EnableEpistemicSyncGovernor scope)
  (.mix (.o epistemic-sync-governor: epistemic-sync-governor-feature)
        scope))
