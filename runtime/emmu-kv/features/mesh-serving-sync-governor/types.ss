;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(emmu-kv +mesh-serving-sync-governor)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export EmmuKvMeshServingSyncFeatureContract)

(def EmmuKvMeshServingSyncFeatureContract
  (make-feature-scope-contract
    'emmu-kv/mesh-serving-sync-governor-feature
    'mesh-serving-sync-governor
    'emmu-kv-single-authority-mesh-serving-sync
    'emmu-kv-native-sync-mesh-governor
    required-export-slot: 'coordinator))
