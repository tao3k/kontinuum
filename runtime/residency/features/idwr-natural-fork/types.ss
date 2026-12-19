;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Contract for Yuanxu feature `(residency +idwr-natural-fork)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ResidencyIdwrNaturalForkFeatureContract)

(def ResidencyIdwrNaturalForkFeatureContract
  (make-feature-scope-contract
    'residency/idwr-natural-fork-feature
    'idwr-natural-fork
    'residency-idwr-natural-fork
    'residency-idwr-natural-fork-speculation-and-pruning))
