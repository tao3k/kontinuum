;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Contract for `Runtime.InferenceContext` (`+context-prefix-feed`).
;;; Delivers unified Prefix-Stable Org+GQL context (`Stratum-0` immutable prefix +
;;; append-only `Stratum-1` causal delta + grounded Causal Action Frontier) from
;;; `Runtime.InferenceContext` down into `Evolution.Optimizing` (`+optimizer`).

(import (only-in :clan/poo/object force-object)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ContextPrefixFeedFeatureContract)

(def ContextPrefixFeedFeatureContract
  (make-feature-scope-contract
    'inference-context/context-prefix-feed-feature
    'context-prefix-feed
    'context-prefix-feed
    'prefix-stable-org-gql-causal-feed-for-evolution
    required-export-slot: 'prefix-feed))

(force-object ContextPrefixFeedFeatureContract)
