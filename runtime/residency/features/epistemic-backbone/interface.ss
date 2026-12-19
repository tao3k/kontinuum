;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(residency +epistemic-backbone)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EpistemicBackboneFeatureContract)
        (only-in "./objects.ss" EnableEpistemicBackbone))

(export Feature)

(.def Feature
  requires: '(residency/frontier-governance)
  implied-modules: '()
  refine: EnableEpistemicBackbone
  contract: EpistemicBackboneFeatureContract)
