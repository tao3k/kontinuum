;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model)
(export StdParetoOverlapExports EnableStdParetoOverlap)

(def StdParetoOverlapExports
  (.o (feature := 'pareto-overlap-optimizer)
      (implementation := 'latency-hiding-sram-occupancy-pareto-solver)
      (prototype := ParetoOverlapOptimizer.)
      (step-us := pareto-overlap-step-us)
      (occupancy := little-law-sram-occupancy)
      (bw-scale := occupancy-effective-bw-scale)
      (select-pareto := select-pareto-min-cost)))

(def (EnableStdParetoOverlap (inherited :~ object?))
  (.o (:: self inherited)
      (pareto-overlap-model := StdParetoOverlapExports)))
