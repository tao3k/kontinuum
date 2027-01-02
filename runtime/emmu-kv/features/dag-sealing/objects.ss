;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +dag-sealing)`.

(import (only-in :clan/poo/object .o object?)
        "./sealing.ss")

(export EmmuKvDagSealingExports
        EnableEmmuKvDagSealing)

(def EmmuKvDagSealingExports
  (.o (feature := 'emmu-kv-dag-sealing)
      (implementation := 'emmu-kv-canonical-fnv64-dag-timeline-sealing)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/interface)
      (dag-sealing-iface := (make-dag-sealing-iface))
      (canonical-json := tl-canonical-json)
      (compute-timeline-cut-seal := compute-timeline-cut-seal)
      (verify-chain-oldest-first := verify-chain-oldest-first)
      (dedupe-merge-bundle-seals := dedupe-merge-bundle-seals)
      (compute-lca-turn := compute-lca-turn)))

(def (EnableEmmuKvDagSealing (inherited :~ object?))
  (.o (:: self inherited)
      (dag-sealing := EmmuKvDagSealingExports)))
