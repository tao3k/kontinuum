;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +plas-epistemic-wavefront)`
;;; (`runtime/emmu-kv/features/plas-epistemic-wavefront/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out PlasEpistemicWavefrontIface)
  EmmuKvPlasEpistemicWavefrontFeatureContract)

(interface PlasEpistemicWavefrontIface
  (make-engine slc-mib base-mib wy-rank wave-sz lam)
  (make-gdn-root dim max-rank init-base)
  (actor-fork! parent child-id)
  (gdn-delta-step! br alpha beta k-vec v-vec)
  (gdn-query br q-vec)
  (gdn-prune! br)
  (gdn-trunk-promote! br)
  (spawn-wavefront-actor!)
  (actor-submit! actor-handle actor-id uct-score sketch-u32)
  (actor-flush-waves! actor-handle wave-size)
  (actor-stop! actor-handle))

(def EmmuKvPlasEpistemicWavefrontFeatureContract
  (make-feature-scope-contract
    'emmu-kv/plas-epistemic-wavefront-feature
    'plas-epistemic-wavefront
    'emmu-kv-plas-epistemic-wavefront
    'emmu-kv-plas-epistemic-lineage-merkle-monoid-and-wavefront-actor
    required-export-slot: 'plas-epistemic-wavefront-iface))
