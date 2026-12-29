;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(dynamical-stability +wavefront-stability)` (`ADS-2/4/5/7/8`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(declare (block) (standard-bindings) (extended-bindings))

(export WavefrontBridgeFeatureContract)

(def WavefrontBridgeFeatureContract
  (make-feature-scope-contract
    'dynamical-stability/wavefront-bridge-feature
    'wavefront-stability
    'dynamical-stability-wavefront-bridge
    'single-pass-zero-fork-wavefront-stability-bridge
    required-export-slot: 'bridge-prototype))
