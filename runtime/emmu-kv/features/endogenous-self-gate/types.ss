;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +endogenous-self-gate)`
;;; (`runtime/emmu-kv/features/endogenous-self-gate/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EndogenousSelfGateIface)
  EmmuKvEndogenousSelfGateFeatureContract)

(interface EndogenousSelfGateIface
  (self-gate! sb x-f32 router-wts-f32 wave-tokens k-max))

(def EmmuKvEndogenousSelfGateFeatureContract
  (make-feature-scope-contract
    'emmu-kv/endogenous-self-gate-feature
    'endogenous-self-gate
    'emmu-kv-endogenous-self-gate
    'emmu-kv-endogenous-self-gated-epistemic-runtime-controller
    required-export-slot: 'endogenous-self-gate-iface))
