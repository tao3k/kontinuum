;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Contract for `(http-plane +delimited-gateway)`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export DelimitedGatewayScopeType)

(def DelimitedGatewayScopeType
  (make-feature-scope-contract
    'http-plane/delimited-gateway
    'delimited-gateway
    'delimited-gateway
    'delimited-continuation-openai-sse-gateway
    required-export-slot: 'policy))
