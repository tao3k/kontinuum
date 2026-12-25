;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Contract for `Runtime.InferenceContext` (`+structural-context-feed`).
;;; Delivers unified multi-mode Org+C4+GQL structural context (`Stratum-0`
;;; shared domain anchor + orthogonal `Stratum-1` operator/trial/frontier nodes
;;; carrying `:EMUU_STRATUM:`, `:C4_RANK:`, `:DEPENDS_ON:`, `:SUPERSEDES:`,
;;; `:INVALIDATES:`) from `Runtime.InferenceContext` down into
;;; `Evolution.Optimizing` (`+optimizer`) and live 5-Mode EMUU-KV serving.

(import (only-in :clan/poo/object force-object)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export StructuralContextFeedFeatureContract)

(def StructuralContextFeedFeatureContract
  (make-feature-scope-contract
    'inference-context/structural-context-feed-feature
    'structural-context-feed
    'structural-context-feed
    'multimode-org-c4-emmu-kv-structural-context-feed
    required-export-slot: 'context-feed))

(force-object StructuralContextFeedFeatureContract)
