;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin compatibility re-export for `kontinuum-serve`.
;;; Domain state, reverse dependency indexing, selective invalidation,
;;; bi-temporal causal cone checks, and the monotonic write ledger live in
;;; `Reasoning.temporal-causality` (`reasoning/temporal-causality/store.ss`).

(import :tao3k/kontinuum/reasoning/temporal-causality/store)
(export (import: :tao3k/kontinuum/reasoning/temporal-causality/store))
