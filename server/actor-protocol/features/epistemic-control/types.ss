;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Contract for `(actor-protocol +epistemic-control)`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export EpistemicControlScopeType)

(def EpistemicControlScopeType
  (make-feature-scope-contract
    'actor-protocol/epistemic-control
    'epistemic-control
    'epistemic-control
    'byte-dfa-dag-think-substrate-control
    required-export-slot: 'policy))
