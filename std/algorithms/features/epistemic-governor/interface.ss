;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export EpistemicGovernorFeature)

(.def EpistemicGovernorFeature
  identity: 'epistemic-governor
  scope-contract: EpistemicGovernorFeatureScopeType
  exports: (.o epistemic-governor: epistemic-governor-feature))
