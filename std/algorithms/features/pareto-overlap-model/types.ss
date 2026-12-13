;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdParetoOverlapFeatureContract)

(def StdParetoOverlapFeatureContract
  (make-feature-scope-contract
    'std/algorithms/pareto-overlap-model-feature
    'pareto-overlap-model
    'pareto-overlap-optimizer
    'latency-hiding-sram-occupancy-pareto-solver))
