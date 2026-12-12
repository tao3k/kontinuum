;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +pingpong-lfu)`.

(import (only-in :clan/poo/object .o object?)
        "./lfu.ss")

(export EmmuKvPingpongLfuExports
        EnableEmmuKvPingpongLfu)

(def EmmuKvPingpongLfuExports
  (.o (feature := 'emmu-kv-pingpong-lfu)
      (implementation := 'emmu-kv-bounded-lfu-zipf-and-actor-double-buffered-pingpong-ring)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/pingpong-lfu/interface)
      (pingpong-lfu-iface := (make-pingpong-lfu-iface))
      (bench! := scheme-pingpong-lfu-bench!)))

(def (EnableEmmuKvPingpongLfu (inherited :~ object?))
  (.o (:: self inherited)
      (pingpong-lfu := EmmuKvPingpongLfuExports)))
