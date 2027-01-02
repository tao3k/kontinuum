;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Contract for Yuanxu feature `(residency +idwr-nodecode-collapse)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ResidencyIdwrNodecodeCollapseFeatureContract)

(def ResidencyIdwrNodecodeCollapseFeatureContract
  (make-feature-scope-contract
    'residency/idwr-nodecode-collapse-feature
    'idwr-nodecode-collapse
    'residency-idwr-nodecode-collapse
    'residency-idwr-quotient-dfa-and-holedag-nodecode-collapse))
