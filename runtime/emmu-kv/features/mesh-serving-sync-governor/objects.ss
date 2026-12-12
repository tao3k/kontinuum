;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +mesh-serving-sync-governor)`.
;;; Exposes the single authoritative EMMU-KV mesh serving synchronization
;;; governor directly on native Gerbil Actor and `:std/sync`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor)

(export EmmuKvMeshServingSyncExports
        EnableEmmuKvMeshServingSync)

(def EmmuKvMeshServingSyncExports
  (.o (feature := 'emmu-kv-single-authority-mesh-serving-sync)
      (implementation := 'emmu-kv-native-sync-mesh-governor)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/mesh-serving-sync-governor/interface)
      (coordinator := MeshServingSyncGovernorCoordinator.)
      (contract := MeshServingSyncContract)
      (summary := mesh-serving-sync-governor-summary)
      (with-owned-lock := mesh-with-owned-lock)
      (create-atomic-seq := create-mesh-atomic-seq)
      (atomic-seq-next! := mesh-atomic-seq-next!)
      (create-oneshot-gate := create-mesh-oneshot-gate)
      (oneshot-gate-try-close! := mesh-oneshot-gate-try-close!)
      (create-refcount-cache := create-mesh-refcount-cache)
      (refcount-cache-acquire! := mesh-refcount-cache-acquire!)
      (refcount-cache-release! := mesh-refcount-cache-release!)
      (refcount-cache-stats := mesh-refcount-cache-stats)
      (create-cow-snapshot-cell := create-mesh-cow-snapshot-cell)
      (cow-snapshot-read := mesh-cow-snapshot-read)
      (cow-snapshot-update! := mesh-cow-snapshot-update!)
      (monotonic-policy-commit! := mesh-monotonic-policy-commit!)
      (daemon-fd-release-once! := mesh-daemon-fd-release-once!)
      (daemon-scheduler-try-start! := mesh-daemon-scheduler-try-start!)
      (daemon-scheduler-stop-and-join! := mesh-daemon-scheduler-stop-and-join!)))

(def (EnableEmmuKvMeshServingSync (inherited :~ object?))
  (.o (:: self inherited)
      (mesh-serving-sync-governor := EmmuKvMeshServingSyncExports)))
