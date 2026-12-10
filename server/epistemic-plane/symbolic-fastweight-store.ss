;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin leaf adapter for `(decode +bitplane-fastweight)` symbolic store.
;;; Canonical single authority lives in
;;; `:tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/store`.

(import :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/store)

(export (import: :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types)
        (import: :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/store))
