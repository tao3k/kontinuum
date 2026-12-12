;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import "../../../contracts/types.ss")
(export SpecRooflineFeatureScopeType)

(def SpecRooflineFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/spec-roofline-feature-scope
    'spec-roofline
    'speculative-roofline-solver
    'coupon-collector-zipf-amdahl-speculative-roofline
    required-export-slot: 'SpeculativeRooflineSolver.))
