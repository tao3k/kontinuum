;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/frontier-governance
;;; Feature:   Thin Server Leaf Adapter over `(residency +frontier-governance)`
;;;            (`:tao3k/kontinuum/runtime/residency/features/frontier-governance/{types,core,depth-exit,coordinator}`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :tao3k/kontinuum/runtime/residency/features/frontier-governance/types
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/coordinator)

(export
  (import: :tao3k/kontinuum/runtime/residency/features/frontier-governance/types)
  (import: :tao3k/kontinuum/runtime/residency/features/frontier-governance/coordinator))
