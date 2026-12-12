;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +async-overlap)` (ADR-0104).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/async-overlap-orchestrator)

(export EmmuAsyncOverlapExports
        EnableEmmuAsyncOverlap)

(def EmmuAsyncOverlapExports
  (.o (feature := 'async-overlap)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/async-overlap/interface)
      (compile-emmu-pingpong-overlap-plan := compile-emmu-pingpong-overlap-plan)
      (compile-emmu-tier-hysteresis-policy := compile-emmu-tier-hysteresis-policy)
      (decide-emmu-block-tier-migration := decide-emmu-block-tier-migration)
      (migrate-emmu-block-tier! := migrate-emmu-block-tier!)
      (execute-emmu-pingpong-unified-steal-fanout! := execute-emmu-pingpong-unified-steal-fanout!)
      (execute-emmu-pingpong-async-engine-fanout! := execute-emmu-pingpong-async-engine-fanout!)))

(def (EnableEmmuAsyncOverlap (inherited :~ object?))
  (.o (:: self inherited)
      (async-overlap := EmmuAsyncOverlapExports)))
