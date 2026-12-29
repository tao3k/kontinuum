;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +epistemic-coupling)`.

(import (only-in :clan/poo/object .o object?)
        "types.ss"
        "coupling.ss")

(export DecodeEpistemicBridgeExports
        EnableDecodeEpistemicBridge)

(def DecodeEpistemicBridgeExports
  (.o (feature := 'byte-dfa-forced-first-epistemic-bridge)
      (implementation := 'zero-copy-dfa-hook-panel-folder-and-srfi226-serving-pipeline)
      (library := 'tao3k/kontinuum/runtime/residency/features/epistemic-coupling/interface)
      (pipeline := EpistemicServingPipeline.)
      (hook-adapter := ByteDfaEpistemicHookAdapter.)
      (panel-folder := DisjointDecisionPanelFolder.)
      (telemetry := EpistemicServingTelemetryCollector.)
      (bridge-iface := default-epistemic-decode-bridge-iface)
      (make-hooks := make-byte-dfa-epistemic-hooks)
      (fold-panels := fold-disjoint-decision-panels)))

(def (EnableDecodeEpistemicBridge (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-coupling := DecodeEpistemicBridgeExports)))
