;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/mcone-stratum-driver
;;; Feature:   Thin Server Leaf Adapter over `(decode +mcone-stratum)`
;;;            (`:tao3k/kontinuum/runtime/decode/features/mcone-stratum/{types,driver}`).
;;;
;;; Strictly ZERO vendor names, ZERO HTTP imports, ZERO C/FFI imports,
;;; ZERO `Any`, ZERO raw locks.

(import :tao3k/kontinuum/runtime/decode/features/mcone-stratum/types
        :tao3k/kontinuum/runtime/decode/features/mcone-stratum/driver)

(export
  (import: :tao3k/kontinuum/runtime/decode/features/mcone-stratum/types)
  (import: :tao3k/kontinuum/runtime/decode/features/mcone-stratum/driver))
