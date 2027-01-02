;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Runtime.continuation` Feature (`+control-sync-governor`).

(import (only-in :clan/poo/object .def .o .mix)
        "../../control-sync-governor.ss")

(export
  control-sync-governor-feature
  EnableControlSyncGovernor)

(.def control-sync-governor-feature
  feature: 'control-sync-governor
  implementation: 'native-actor-sync-governed-serving-control-plane
  engine: ControlSyncGovernorCoordinator.)

(def (EnableControlSyncGovernor scope)
  (.mix (.o control-sync-governor: control-sync-governor-feature)
        scope))
