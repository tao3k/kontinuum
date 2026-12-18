;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(dynamical-stability +wavefront-bridge)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" WavefrontBridgeFeatureContract)
        (only-in "./objects.ss" EnableWavefrontBridge))

(declare (block) (standard-bindings) (extended-bindings))

(export Feature)

(.def Feature
  requires: '(budget-envelope phase-governor speculative-loop-veto)
  implied-modules: '()
  refine: EnableWavefrontBridge
  contract: WavefrontBridgeFeatureContract)
