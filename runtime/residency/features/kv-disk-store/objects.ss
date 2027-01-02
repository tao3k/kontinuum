;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +kv-disk-store)`.

(import (only-in :clan/poo/object .o object?)
        "./store.ss")

(export EmmuKvDiskStoreExports
        EnableEmmuKvDiskStore)

(def EmmuKvDiskStoreExports
  (.o (feature := 'emmu-kv-disk-store)
      (implementation := 'emmu-kv-content-addressed-nvme-prefix-store)
      (library := 'tao3k/kontinuum/runtime/residency/features/kv-disk-store/interface)
      (kv-disk-store-iface := (make-kv-disk-store-iface))
      (configure-kv-disk-store! := configure-kv-disk-store!)
      (shutdown-kv-disk-store! := shutdown-kv-disk-store!)
      (kv-disk-store-enabled? := kv-disk-store-enabled?)
      (kv-disk-persist-prefix! := kv-disk-persist-prefix!)
      (kv-disk-restore-prefix! := kv-disk-restore-prefix!)
      (kv-disk-set-floor-pressure-fn! := kv-disk-set-floor-pressure-fn!)
      (kv-disk-store-metrics := kv-disk-store-metrics)
      (reset-kv-disk-store-stats! := reset-kv-disk-store-stats!)))

(def (EnableEmmuKvDiskStore (inherited :~ object?))
  (.o (:: self inherited)
      (kv-disk-store := EmmuKvDiskStoreExports)))
