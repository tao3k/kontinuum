;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin compatibility re-export for `Server.http-gateway`.
;;; Domain state, reverse dependency indexing, selective invalidation,
;;; bi-temporal causal cone checks, and the monotonic write ledger live in
;;; `Runtime.temporal-causality` (`runtime/temporal-causality/store.ss`),
;;; projected from `tao3k/agentic-ai-lab`'s `temporal-causality` semantics.

(import "../../runtime/temporal-causality/store.ss")
(export (import: "../../runtime/temporal-causality/store.ss"))
