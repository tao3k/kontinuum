;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +plas-epistemic-wavefront)`.

(import (only-in :clan/poo/object .o object?)
        "./wavefront.ss")

(export EmmuKvPlasEpistemicWavefrontExports
        EnableEmmuKvPlasEpistemicWavefront)

(def EmmuKvPlasEpistemicWavefrontExports
  (.o (feature := 'emmu-kv-plas-epistemic-wavefront)
      (implementation := 'emmu-kv-plas-epistemic-lineage-merkle-monoid-and-wavefront-actor)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/plas-epistemic-wavefront/interface)
      (plas-epistemic-wavefront-iface := (make-plas-epistemic-wavefront-iface))
      (make-engine := make-plas-epistemic-engine)
      (make-gdn-root := make-epistemic-gdn-root)
      (spawn-wavefront-actor! := plas-spawn-wavefront-actor!)
      (contract-admitted? := plas-epistemic-wavefront-contract-admitted?)))

(def (EnableEmmuKvPlasEpistemicWavefront (inherited :~ object?))
  (.o (:: self inherited)
      (plas-epistemic-wavefront := EmmuKvPlasEpistemicWavefrontExports)))
