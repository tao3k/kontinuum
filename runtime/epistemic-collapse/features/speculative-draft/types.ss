;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(decode +speculative-draft)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export DecodeSpeculativeDraftFeatureContract)

(def DecodeSpeculativeDraftFeatureContract
  (make-feature-scope-contract
    'decode/speculative-draft-feature
    'speculative-draft
    'decode-single-authority-speculative-draft
    'decode-borrow-fenced-speculative-draft-coordinator
    required-export-slot: 'draft-coordinator))
