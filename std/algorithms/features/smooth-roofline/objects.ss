;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/smooth-roofline)
(export StdSmoothRooflineExports EnableStdSmoothRoofline)

(def StdSmoothRooflineExports
  (.o (feature := 'smooth-roofline-optimizer)
      (implementation := 'williams-waterman-patterson-smooth-roofline-pareto-solver)
      (prototype := SmoothRooflineOptimizer.)
      (step-us := smooth-roofline-step-us)
      (occupancy := little-law-sram-occupancy)
      (bw-scale := occupancy-effective-bw-scale)
      (select-pareto := select-pareto-min-cost)))

(def (EnableStdSmoothRoofline (inherited :~ object?))
  (.o (:: self inherited)
      (smooth-roofline := StdSmoothRooflineExports)))
