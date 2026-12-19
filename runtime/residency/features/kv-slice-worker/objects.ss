;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +kv-slice-worker)`.

(import (only-in :clan/poo/object .o object?)
        "./worker.ss")

(export EmmuKvSliceWorkerExports
        EnableEmmuKvSliceWorker)

(def EmmuKvSliceWorkerExports
  (.o (feature := 'emmu-kv-slice-worker)
      (implementation := 'emmu-kv-bounded-slice-background-copy-worker)
      (library := 'tao3k/kontinuum/runtime/residency/features/kv-slice-worker/interface)
      (kv-slice-worker-iface := (make-kv-slice-worker-iface))
      (kv-tiering-enabled? := kv-tiering-enabled?)
      (kv-dram-pool-enabled? := kv-dram-pool-enabled?)
      (kv-async-prefetch-enabled? := kv-async-prefetch-enabled?)
      (kv-prefetch-gate-mode := kv-prefetch-gate-mode)
      (kv-slice-slabs-config := kv-slice-slabs-config)
      (set-kv-slice-slabs-cap! := set-kv-slice-slabs-cap!)
      (current-copy-ms-per-blk := current-copy-ms-per-blk)
      (record-copy-rate-obs! := record-copy-rate-obs!)
      (start-kv-prefetch-worker! := start-kv-prefetch-worker!)
      (reset-kv-slice-worker-stats! := reset-kv-slice-worker-stats!)))

(def (EnableEmmuKvSliceWorker (inherited :~ object?))
  (.o (:: self inherited)
      (kv-slice-worker := EmmuKvSliceWorkerExports)))
