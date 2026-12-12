;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +tiered-pyramid-ring)` (ADR-0111).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/tiered-pyramid-ring)

(export EmmuTieredPyramidRingExports
        EnableEmmuTieredPyramidRing)

(def EmmuTieredPyramidRingExports
  (.o (feature := 'tiered-pyramid-ring)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/tiered-pyramid-ring/interface)
      (emmu-has-tiered-pyramid-ring? := emmu-has-tiered-pyramid-ring?)
      (open-tiered-pyramid-ring-engine! := open-tiered-pyramid-ring-engine!)
      (close-tiered-pyramid-ring-engine! := close-tiered-pyramid-ring-engine!)
      (requant-tiered-vpt-cold-to-q2! := requant-tiered-vpt-cold-to-q2!)
      (restore-tiered-vpt-full-q4k! := restore-tiered-vpt-full-q4k!)
      (execute-tiered-pyramid-megawave-ring! := execute-tiered-pyramid-megawave-ring!)))

(def (EnableEmmuTieredPyramidRing (inherited :~ object?))
  (.o (:: self inherited)
      (tiered-pyramid-ring := EmmuTieredPyramidRingExports)))
