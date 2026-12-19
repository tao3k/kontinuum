;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../lossless-gemv-cegar-planner.ss")

(export lossless-gemv-cegar-planner-feature EnableLosslessGemvCegarPlanner)

(.def lossless-gemv-cegar-planner-feature
  feature: 'lossless-gemv-cegar-planner
  implementation: 'zero-ulp-soa-coalescing-cone-cegar
  (LosslessGemvCegarPlanner. := LosslessGemvCegarPlanner.)
  (select-quant-alignment-mode := select-quant-alignment-mode)
  (repack-q6k-to-soa := repack-q6k-to-soa)
  (unpack-q6k-from-soa := unpack-q6k-from-soa)
  (repack-iq4xs-to-soa := repack-iq4xs-to-soa)
  (unpack-iq4xs-from-soa := unpack-iq4xs-from-soa)
  (coalesce-wave-experts-page-order := coalesce-wave-experts-page-order)
  (build-spherical-cone-index := build-spherical-cone-index)
  (prune-lmhead-cones-cauchy-schwarz := prune-lmhead-cones-cauchy-schwarz)
  (plan-cegar-surgical-refinement := plan-cegar-surgical-refinement))

(def (EnableLosslessGemvCegarPlanner (inherited :~ object?))
  (.o (:: self inherited)
      (lossless-gemv-cegar-planner := lossless-gemv-cegar-planner-feature)))
