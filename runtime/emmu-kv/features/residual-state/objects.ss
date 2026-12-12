;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +residual-state)` (ADR-0191).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu)

(export EmmuResidualStateExports
        EnableEmmuResidualState)

(def EmmuResidualStateExports
  (.o (feature := 'residual-state)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/residual-state/interface)
      (residual-mixin := ResidualStateMixin.)))

(def (EnableEmmuResidualState (inherited :~ object?))
  (.o (:: self inherited)
      (residual-state := EmmuResidualStateExports)))
