;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export SpecRooflineFeature)

(.def SpecRooflineFeature
  identity: 'spec-roofline
  scope-contract: SpecRooflineFeatureScopeType
  exports: (.o spec-roofline: spec-roofline-feature))
