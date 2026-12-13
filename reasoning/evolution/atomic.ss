;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure SSOT facade re-exporting Tier-1 lock-free atomic fixnum counters and
;;; 3-state one-shot continuation cells from `:tao3k/kontinuum/std/ops/atomic-cell-ops`.

(import :tao3k/kontinuum/std/ops/atomic-cell-ops)

(export (import: :tao3k/kontinuum/std/ops/atomic-cell-ops))
