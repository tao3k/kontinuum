;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Server Leaf Adapter (`server/delimited-control/epistemic-boot-barrier.ss`).
;;; Single authoritative owner: `(emmu-kv +short-circuit-serving)`
;;; (`runtime/emmu-kv/features/short-circuit-serving/boot-barrier.ss`).

(import :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/types
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/boot-barrier)

(export (import: :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/types)
        (import: :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/boot-barrier))
