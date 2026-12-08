;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export LosslessGemvCegarPlannerFeature)

(.def LosslessGemvCegarPlannerFeature
  identity: 'lossless-gemv-cegar-planner
  scope-contract: LosslessGemvCegarPlannerFeatureScopeType
  exports: (.o lossless-gemv-cegar-planner: lossless-gemv-cegar-planner-feature))
