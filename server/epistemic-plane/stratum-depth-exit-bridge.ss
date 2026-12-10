;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/stratum-depth-exit-bridge
;;; Feature:   Thin Server Leaf Adapter over `(residency +frontier-governance)`
;;;            (`:tao3k/kontinuum/runtime/residency/features/frontier-governance/stratum-exit`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :tao3k/kontinuum/runtime/residency/features/frontier-governance/stratum-exit)

(export
  (import: :tao3k/kontinuum/runtime/residency/features/frontier-governance/stratum-exit))
