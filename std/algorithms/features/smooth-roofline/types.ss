;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdSmoothRooflineFeatureContract)

(def StdSmoothRooflineFeatureContract
  (make-feature-scope-contract
    'std/algorithms/smooth-roofline-feature
    'smooth-roofline
    'smooth-roofline-optimizer
    'williams-waterman-patterson-smooth-roofline-pareto-solver
    required-export-slot: 'prototype))
