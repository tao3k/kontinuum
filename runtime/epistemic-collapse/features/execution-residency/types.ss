;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(decode +execution-residency)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export DecodeExecutionResidencyFeatureContract)

(def DecodeExecutionResidencyFeatureContract
  (make-feature-scope-contract
    'decode/execution-residency-feature
    'execution-residency
    'decode-execution-residency
    'multi-platform-decode-residency-governor
    required-export-slot: 'governor))
