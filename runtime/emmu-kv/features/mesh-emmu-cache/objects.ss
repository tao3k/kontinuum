;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +mesh-emmu-cache)`.

(import (only-in :clan/poo/object .o object?)
        "./cache.ss")

(export EmmuKvMeshEmmuCacheExports
        EnableEmmuKvMeshEmmuCache)

(def EmmuKvMeshEmmuCacheExports
  (.o (feature := 'emmu-kv-mesh-emmu-cache)
      (implementation := 'emmu-kv-dual-plane-arena-split-merkle-packstore-cache)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/interface)
      (mesh-emmu-cache-iface := (make-mesh-emmu-cache-iface))
      (UnifiedMeshEmmuCache. := UnifiedMeshEmmuCache.)
      (open-cache! := open-mesh-emmu-cache!)
      (close-cache! := close-mesh-emmu-cache!)
      (publish-turn! := emmu-cache-publish-turn!)
      (fork-session! := emmu-cache-fork-session!)
      (park-session! := emmu-cache-park-session!)
      (recall-session! := emmu-cache-recall-session!)
      (compact-session! := emmu-cache-compact-session!)
      (retract-session-only! := emmu-cache-retract-session-only!)
      (compact-pack-now! := emmu-cache-compact-pack-now!)
      (rehydrate-symbolic-entry! := emmu-cache-rehydrate-symbolic-entry!)
      (pack-stats-alist := emmu-cache-pack-stats-alist)
      (get-session := emmu-cache-get-session)
      (next-dred-epoch! := emmu-cache-next-dred-epoch!)
      (record-tenant-reject! := emmu-cache-record-tenant-reject!)
      (telemetry-alist := emmu-cache-telemetry-alist)
      (contract-admitted? := mesh-emmu-cache-contract-admitted?)))

(def (EnableEmmuKvMeshEmmuCache (inherited :~ object?))
  (.o (:: self inherited)
      (mesh-emmu-cache := EmmuKvMeshEmmuCacheExports)))
