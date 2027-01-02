;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdOpsTensorAlgebraFeatureScopeType)

(def StdOpsTensorAlgebraFeatureScopeType
  (make-feature-scope-contract
    'std/ops/tensor-algebra-feature-scope
    'tensor-algebra
    'std-ops-tensor-algebra
    'tier1-pure-tensor-algebra-and-fusion-oracle
    required-export-slot: 'StdOpCatalog.))
