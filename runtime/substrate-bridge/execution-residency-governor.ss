;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin substrate-edge re-export bridge for `execution-residency-governor` pointing strictly downward
;;; to its Tier-1 Single Source of Truth (`:tao3k/kontinuum/std/lease/execution-residency-governor`).
;;; Production code outside `runtime/substrate-bridge/` must import `:tao3k/kontinuum/std/lease/execution-residency-governor`
;;; directly (`NON_SUBSTRATE_IMPORTS_DECOUPLED_SUBSTRATE_MODULES = 0`).

(import :tao3k/kontinuum/std/lease/execution-residency-governor)

(export (import: :tao3k/kontinuum/std/lease/execution-residency-governor))
