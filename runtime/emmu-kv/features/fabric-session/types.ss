;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(emmu-kv +fabric-session)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export EmmuKvFabricSessionFeatureContract)

(def EmmuKvFabricSessionFeatureContract
  (make-feature-scope-contract
    'emmu-kv/fabric-session-feature
    'fabric-session
    'emmu-kv-single-authority-fabric-session
    'emmu-kv-native-sync-fabric-session
    required-export-slot: 'coordinator))
