;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdOpsConcurrencyPrimitivesFeatureScopeType)

(def StdOpsConcurrencyPrimitivesFeatureScopeType
  (make-feature-scope-contract
    'std/ops/concurrency-primitives-feature-scope
    'concurrency-primitives
    'std-ops-concurrency-primitives
    'tier1-pure-atomic-latch-gate-clock-primitives
    required-export-slot: 'modules))
