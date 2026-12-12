;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Interface for `Std.Algorithms` Feature (`+epistemic-decision-packstore`).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EpistemicDecisionPackStoreFeatureScopeType)
        (only-in "./objects.ss" EnableEpistemicDecisionPackStore))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEpistemicDecisionPackStore
  contract: EpistemicDecisionPackStoreFeatureScopeType)
