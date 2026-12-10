;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/epistemic-decode-bridge
;;; Feature:   Thin Server Leaf Adapter over `(decode +epistemic-bridge)`
;;;            (`:tao3k/kontinuum/runtime/decode/features/epistemic-bridge/{types,bridge}`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :tao3k/kontinuum/runtime/decode/features/epistemic-bridge/types
        :tao3k/kontinuum/runtime/decode/features/epistemic-bridge/bridge)

(export
  (import: :tao3k/kontinuum/runtime/decode/features/epistemic-bridge/types)
  (import: :tao3k/kontinuum/runtime/decode/features/epistemic-bridge/bridge))
