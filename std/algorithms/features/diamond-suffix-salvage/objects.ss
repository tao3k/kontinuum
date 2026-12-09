;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../diamond-suffix-salvage.ss")

(export diamond-suffix-salvage-feature EnableDiamondSuffixSalvage)

(.def diamond-suffix-salvage-feature
  feature: 'diamond-suffix-salvage
  implementation: 'native-c4-diamond-hot-suffix-salvage-composer
  (DiamondWaveComposer. := DiamondWaveComposer.)
  (diamond-linearize-nodes := diamond-linearize-nodes)
  (diamond-count-node-visits := diamond-count-node-visits)
  (make-empty-hot-suffix := make-empty-hot-suffix)
  (capture-hot-suffix := capture-hot-suffix)
  (plan-hot-suffix-graft := plan-hot-suffix-graft)
  (make-diamond-wave-context := make-diamond-wave-context))

(def (EnableDiamondSuffixSalvage (inherited :~ object?))
  (.o (:: self inherited)
      (diamond-suffix-salvage := diamond-suffix-salvage-feature)))
