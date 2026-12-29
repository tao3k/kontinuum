;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Contract for `(http-plane +microkernel-gateway)`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export MicrokernelGatewayScopeType)

(def MicrokernelGatewayScopeType
  (make-feature-scope-contract
    'http-plane/microkernel-gateway
    'microkernel-gateway
    'microkernel-gateway
    'resumable-microkernel-and-head-bank-http-gateway
    required-export-slot: 'policy))
