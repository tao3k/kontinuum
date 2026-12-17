;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Contract for Yuanxu feature `(residency +idwr-span-stream)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ResidencyIdwrSpanStreamFeatureContract)

(def ResidencyIdwrSpanStreamFeatureContract
  (make-feature-scope-contract
    'residency/idwr-span-stream-feature
    'idwr-span-stream
    'residency-idwr-span-stream
    'residency-idwr-span-first-stream-and-lcp-prefix-lifecycle))
