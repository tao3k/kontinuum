;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(dynamical-stability +cjk-stability)` (`SB-34b`).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" CjkStabilityFeatureContract)
        (only-in "./objects.ss" EnableCjkStability))

(export Feature)

(.def Feature
  requires: '(causal-stability/budget-envelope causal-stability/speculative-loop-veto)
  implied-modules: '()
  refine: EnableCjkStability
  contract: CjkStabilityFeatureContract)
