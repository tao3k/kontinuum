;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(recurrent-state +tier-block-pool)` (`REQ-DELC-69`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export TierBlockPoolFeatureContract)

(def TierBlockPoolFeatureContract
  (make-feature-scope-contract
    'recurrent-state/tier-block-pool-feature
    'tier-block-pool
    'recurrent-state-tier-block-pool
    'lock-free-cas-cow-tiered-kv-block-pool
    required-export-slot: 'policy))
