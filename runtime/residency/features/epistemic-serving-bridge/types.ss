;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +epistemic-serving-bridge)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EpistemicServingBridgeIface)
  ResidencyEpistemicServingBridgeFeatureContract)

(interface EpistemicServingBridgeIface
  (online? br)
  (still-slabs-audit br)
  (telemetry-snapshot)
  (semantic-cone-affected? mutated-keys))

(def ResidencyEpistemicServingBridgeFeatureContract
  (make-feature-scope-contract
    'residency/epistemic-serving-bridge-feature
    'epistemic-serving-bridge
    'residency-epistemic-serving-bridge
    'residency-live-epistemic-serving-bridge-and-pipeline))
