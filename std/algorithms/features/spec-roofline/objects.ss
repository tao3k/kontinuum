;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../spec-roofline.ss")

(export spec-roofline-feature EnableSpecRoofline)

(.def spec-roofline-feature
  feature: 'speculative-roofline-solver
  implementation: 'coupon-collector-zipf-amdahl-speculative-roofline
  (SpeculativeRooflineSolver. := SpeculativeRooflineSolver.)
  (estimate-decode-roofline := estimate-decode-roofline)
  (estimate-platform-roofline := estimate-platform-roofline)
  (select-optimal-gamma := select-optimal-gamma)
  (select-platform-optimal-gamma := select-platform-optimal-gamma))

(def (EnableSpecRoofline (inherited :~ object?))
  (.o (:: self inherited)
      (spec-roofline := spec-roofline-feature)))
