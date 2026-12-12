;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +slab-buffer-pool)`.

(import (only-in :clan/poo/object .o object?)
        "./pool.ss")

(export EmmuKvSlabBufferPoolExports
        EnableEmmuKvSlabBufferPool)

(def EmmuKvSlabBufferPoolExports
  (.o (feature := 'emmu-kv-slab-buffer-pool)
      (implementation := 'emmu-kv-lockfree-bounded-slab-buffer-pool-and-oneshot-lease)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/interface)
      (slab-buffer-pool-iface := (make-slab-buffer-pool-iface))
      (make-slab-pool := make-slab-pool)
      (acquire! := slab-pool-acquire!)
      (release! := slab-pool-release!)
      (stats := slab-pool-stats)
      (new-slab-lease := new-slab-lease)
      (release-lease! := slab-lease-release!)))

(def (EnableEmmuKvSlabBufferPool (inherited :~ object?))
  (.o (:: self inherited)
      (slab-buffer-pool := EmmuKvSlabBufferPoolExports)))
