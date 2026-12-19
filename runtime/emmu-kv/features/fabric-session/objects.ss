;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +fabric-session)`.
;;; Exposes the single authoritative EMMU-KV fabric session, zero-raw-mutex
;;; storage/transport, monotonic profile-bundle, and atomic epoch-ledger
;;; governance surface natively on Gerbil Actor and `:std/sync`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/fabric-session)

(export EmmuKvFabricSessionExports
        EnableEmmuKvFabricSession)

(def EmmuKvFabricSessionExports
  (.o (feature := 'emmu-kv-single-authority-fabric-session)
      (implementation := 'emmu-kv-native-sync-fabric-session)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/fabric-session/interface)
      (coordinator := EmmuKvFabricSessionCoordinator.)
      (regime-owned-guards? := fabric-session-regime-owned-guards?)
      (telemetry-hash := fabric-session-telemetry-hash)
      (arena-open := fabric-session-arena-open)
      (arena-close! := fabric-session-arena-close!)
      (bundle-install! := fabric-session-bundle-install!)
      (bundle-rollback! := fabric-session-bundle-rollback!)
      (bundle-generation := fabric-session-bundle-generation)
      (epoch-read := fabric-session-epoch-read)
      (epoch-persist! := fabric-session-epoch-persist!)
      (memo-create := fabric-session-memo-create)
      (memo-destroy! := fabric-session-memo-destroy!)
      (memo-closed? := fabric-session-memo-closed?)
      (ring-create := fabric-session-ring-create)
      (ring-destroy! := fabric-session-ring-destroy!)
      (ring-destroyed? := fabric-session-ring-destroyed?)))

(def (EnableEmmuKvFabricSession (inherited :~ object?))
  (.o (:: self inherited)
      (fabric-session := EmmuKvFabricSessionExports)))
