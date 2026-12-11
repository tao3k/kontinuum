;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(continuation +effect-handlers)`
;;; (`runtime/continuation/features/effect-handlers/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EffectHandlersIface)
  ContinuationEffectHandlersFeatureContract)

(interface EffectHandlersIface
  (make-table pairs)
  (handler-installed? tag)
  (with-handlers table thunk)
  (perform! tag payload)
  (try-perform! tag payload default-val)
  (metrics)
  (reset-metrics!)
  (current-epoch)
  (with-epoch epoch thunk))

(def ContinuationEffectHandlersFeatureContract
  (make-feature-scope-contract
    'continuation/effect-handlers-feature
    'effect-handlers
    'continuation-effect-handlers
    'continuation-delimited-algebraic-effect-handlers-and-syntax
    required-export-slot: 'effect-handlers-iface))
