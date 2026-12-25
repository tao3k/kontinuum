;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Reasoning.evolution` Feature (`+reasoning-sync-governor`).

(import (only-in :clan/poo/object .def .o .mix)
        "../../reasoning-sync-governor.ss")

(export
  reasoning-sync-governor-feature
  EnableReasoningSyncGovernor)

(.def reasoning-sync-governor-feature
  feature: 'reasoning-sync-governor
  implementation: 'native-actor-sync-governed-reasoning-epistemic-plane
  engine: ReasoningSyncGovernorCoordinator.)

(def (EnableReasoningSyncGovernor scope)
  (.mix (.o reasoning-sync-governor: reasoning-sync-governor-feature)
        scope))
