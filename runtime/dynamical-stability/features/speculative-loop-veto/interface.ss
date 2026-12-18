;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(dynamical-stability +speculative-loop-veto)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" SpeculativeLoopVetoFeatureContract)
        (only-in "./objects.ss" EnableSpeculativeLoopVeto))

(declare (block) (standard-bindings) (extended-bindings))

(export Feature)

(.def Feature
  requires: '(budget-envelope)
  implied-modules: '()
  refine: EnableSpeculativeLoopVeto
  contract: SpeculativeLoopVetoFeatureContract)
