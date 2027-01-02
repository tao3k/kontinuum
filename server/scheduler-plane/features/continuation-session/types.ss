;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Contract for `(scheduler-plane +continuation-session)`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export ContinuationSessionScopeType)

(def ContinuationSessionScopeType
  (make-feature-scope-contract
    'scheduler-plane/continuation-session
    'continuation-session
    'continuation-session
    'srfi226-continuation-vm-and-device-span-actuator
    required-export-slot: 'policy))
