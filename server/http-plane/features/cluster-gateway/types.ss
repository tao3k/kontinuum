;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Contract for `(http-plane +cluster-gateway)`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export ClusterGatewayScopeType)

(def ClusterGatewayScopeType
  (make-feature-scope-contract
    'http-plane/cluster-gateway
    'cluster-gateway
    'cluster-gateway
    'emmu-cluster-router-and-mesh-http-gateway
    required-export-slot: 'policy))
