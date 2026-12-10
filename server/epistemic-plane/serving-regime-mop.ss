;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin leaf adapter for `(decode +serving-regime-mop)`.
;;; Canonical single authority lives in
;;; `:tao3k/kontinuum/runtime/decode/features/serving-regime-mop/engine`.

(import :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/types
        :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/engine)

(export (import: :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/types)
        (import: :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/engine))
