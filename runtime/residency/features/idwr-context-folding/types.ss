;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Contract for Yuanxu feature `(residency +idwr-context-folding)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ResidencyIdwrContextFoldingFeatureContract)

(def ResidencyIdwrContextFoldingFeatureContract
  (make-feature-scope-contract
    'residency/idwr-context-folding-feature
    'idwr-context-folding
    'residency-idwr-context-folding
    'residency-idwr-ics-org-babel-gql-emmu-context-folding))
