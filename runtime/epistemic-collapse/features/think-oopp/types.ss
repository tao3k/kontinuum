;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(epistemic-collapse +think-oopp)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export EpistemicCollapseThinkOoppFeatureContract)

(def EpistemicCollapseThinkOoppFeatureContract
  (make-feature-scope-contract
    'epistemic-collapse/think-oopp-feature
    'think-oopp
    'epistemic-collapse-think-oopp
    'phase-stratified-think-collapse-and-oopp-policy
    required-export-slot: 'policy))
