;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Contract for `(scheduler-plane +speculative-cascade)`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export SpeculativeCascadeScopeType)

(def SpeculativeCascadeScopeType
  (make-feature-scope-contract
    'scheduler-plane/speculative-cascade
    'speculative-cascade
    'speculative-cascade
    'actor-self-spec-and-jepa-cascade
    required-export-slot: 'policy))
