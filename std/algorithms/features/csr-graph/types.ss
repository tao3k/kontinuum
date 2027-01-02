;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdCsrGraphFeatureContract)

(def StdCsrGraphFeatureContract
  (make-feature-scope-contract
    'std/algorithms/csr-graph-feature
    'csr-graph
    'csr-graph-analyzer
    'csr-tarjan-scc-critical-path-and-dirty-cone
    required-export-slot: 'prototype))
