;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +merkle-hybrid)` (ADR-0105).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph)

(export EmmuMerkleHybridExports
        EnableEmmuMerkleHybrid)

(def EmmuMerkleHybridExports
  (.o (feature := 'merkle-hybrid)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/merkle-hybrid/interface)
      (layer-kind-gdn-5tier := +emmu-layer-kind-gdn-5tier+)
      (layer-kind-gqa-mix1024x := +emmu-layer-kind-gqa-mix1024x+)
      (make-periodic-hybrid-layer-schedule := make-periodic-hybrid-layer-schedule)
      (seal-and-dedup-emmu-merkle-prefix! := seal-and-dedup-emmu-merkle-prefix!)
      (compile-emmu-hybrid-layer-graph-plan := compile-emmu-hybrid-layer-graph-plan)
      (execute-emmu-hybrid-graph-pingpong-fanout! := execute-emmu-hybrid-graph-pingpong-fanout!)))

(def (EnableEmmuMerkleHybrid (inherited :~ object?))
  (.o (:: self inherited)
      (merkle-hybrid := EmmuMerkleHybridExports)))
