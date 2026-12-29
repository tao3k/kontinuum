;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP route adapter for `/v1/lookahead/{telemetry,cooldown-reset,slack-plan}`
;;; (`server/http-plane/features/microkernel-gateway/lookahead-plane.ss`).
;;; Core speculative lookahead coordinator and effect handlers live in
;;; `Runtime.residency` `(residency +lookahead-prefetch)`.

(import :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/lookahead-http)

(export dispatch-lookahead-route)

;; Composable IoC HTTP router bound to a live `lookahead-prefetch-coordinator`.
(def (dispatch-lookahead-route (c : lookahead-prefetch-coordinator)
                               (method : :string)
                               (path : :string)
                               (body : :string))
  (dispatch-lookahead-route-with-callbacks
    (lambda () (lookahead-coordinator-telemetry c))
    (lambda () (lookahead-reset-cooldown! c))
    method path body))
