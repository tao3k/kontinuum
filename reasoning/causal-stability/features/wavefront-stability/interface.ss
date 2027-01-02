;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(dynamical-stability +wavefront-stability)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature (import: "./types.ss") (import: "./objects.ss"))

(.def Feature
  requires: '(causal-stability/budget-envelope causal-stability/phase-governor causal-stability/speculative-loop-veto)
  implied-modules: '()
  refine: EnableWavefrontBridge
  contract: WavefrontBridgeFeatureContract)
