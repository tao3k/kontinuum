;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Std.Algorithms` Feature (`+epistemic-fabric-governor`).

(import (only-in :clan/poo/object .def .o .mix)
        "../../epistemic-fabric-governor.ss")

(export
  epistemic-fabric-governor-feature
  EnableEpistemicFabricGovernor)

(.def epistemic-fabric-governor-feature
  feature: 'epistemic-fabric-governor
  implementation: 'still-slab-conserved-burn-lease-and-replay-fabric
  engine: EpistemicFabricGovernorEngine.)

(def (EnableEpistemicFabricGovernor scope)
  (.mix (.o epistemic-fabric-governor: epistemic-fabric-governor-feature)
        scope))
