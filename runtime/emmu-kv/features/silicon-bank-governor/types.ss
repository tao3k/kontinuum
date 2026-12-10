;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(emmu +silicon-bank-governor)` (`REQ-DELC-71`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export SiliconBankGovernorFeatureContract)

(def SiliconBankGovernorFeatureContract
  (make-feature-scope-contract
    'emmu/silicon-bank-governor-feature
    'silicon-bank-governor
    'emmu-silicon-bank-governor
    'continuous-1-lipschitz-silicon-bank-governor-and-atomic-counters
    required-export-slot: 'policy))
