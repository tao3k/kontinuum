;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +kv-tiering)`.

(import (only-in :clan/poo/object .o object?)
        "./offload.ss"
        "./tiering.ss")

(export EmmuKvTieringExports
        EnableEmmuKvTiering)

(def EmmuKvTieringExports
  (.o (feature := 'emmu-kv-tiering)
      (implementation := 'emmu-kv-two-tier-offload-prefetch-and-admission)
      (library := 'tao3k/kontinuum/runtime/residency/features/kv-tiering/interface)
      (kv-tiering-iface := (make-kv-tiering-iface))
      (configure-kv-dram-pool! := configure-kv-dram-pool!)
      (kv-tiering-dram-cap := kv-tiering-dram-cap)
      (kv-offload-set-dram-floor-cap-bytes! := kv-offload-set-dram-floor-cap-bytes!)
      (kv-offload-dram-floor-cap-bytes := kv-offload-dram-floor-cap-bytes)
      (kv-offload-set-host-budget-mb! := kv-offload-set-host-budget-mb!)
      (kv-offload-host-budget-mb := kv-offload-host-budget-mb)
      (kv-tiering-hint-prefetch! := kv-tiering-hint-prefetch!)
      (drive-async-prefetches! := drive-async-prefetches!)
      (offload-cold-kv-for-headroom! := offload-cold-kv-for-headroom!)
      (restore-pinned-entry-to-hbm! := restore-pinned-entry-to-hbm!)
      (admit-headroom-check! := admit-headroom-check!)
      (kv-tiering-metrics := kv-tiering-metrics)
      (reset-kv-tiering-stats! := reset-kv-tiering-stats!)))

(def (EnableEmmuKvTiering (inherited :~ object?))
  (.o (:: self inherited)
      (kv-tiering := EmmuKvTieringExports)))
