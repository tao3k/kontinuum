;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +mixed-kv-tier)` (ADR-0103).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor)

(export EmmuMixedKvTierExports
        EnableEmmuMixedKvTier)

(def EmmuMixedKvTierExports
  (.o (feature := 'mixed-kv-tier)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/mixed-kv-tier/interface)
      (tier-q8-hot := +emmu-kv-tier-q8-hot+)
      (tier-q4-warm := +emmu-kv-tier-q4-warm+)
      (make-emmu-mixed-kv-tier-table := make-emmu-mixed-kv-tier-table)
      (compile-emmu-mixed-kv-2d-plan := compile-emmu-mixed-kv-2d-plan)
      (quantize-emmu-q4-kv-slab! := quantize-emmu-q4-kv-slab!)
      (execute-emmu-mixed-kv-2d-fanout! := execute-emmu-mixed-kv-2d-fanout!)))

(def (EnableEmmuMixedKvTier (inherited :~ object?))
  (.o (:: self inherited)
      (mixed-kv-tier := EmmuMixedKvTierExports)))
