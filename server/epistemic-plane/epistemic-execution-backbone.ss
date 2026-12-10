;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/epistemic-execution-backbone
;;; Feature:   Thin Server Leaf Adapter over `(residency +epistemic-backbone)`
;;;            (`:tao3k/kontinuum/runtime/residency/features/epistemic-backbone/{types,backbone,pipeline}`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/types
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/backbone
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline)

(export
  (import: :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/types)
  (import: :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/backbone)
  (import: :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline))
