;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +spectral-basis)`
;;; (`runtime/emmu-kv/features/spectral-basis/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SpectralBasisIface)
  EmmuKvSpectralBasisFeatureContract)

(interface SpectralBasisIface
  (build-from-index! gidx router-tensor exps-tensor r-k n-experts rpe)
  (build! gguf-path router-tensor exps-tensor r-k n-experts rpe)
  (build-from-context! gguf-path exps-tensor ctx-x-f32 n-ctx-tokens r-k n-experts rpe)
  (build-basis-only! ctx-x-f32 n-ctx-tokens h-dim r-k)
  (close! sb)
  (manifold-forward! sb expert-idx x-f32 wave-tokens)
  (orthogonal-upgrade! sb gguf-path exps-tensor expert-idx x-f32 z-f32
                       dirty-mask-u32 wave-tokens io-y-f32))

(def EmmuKvSpectralBasisFeatureContract
  (make-feature-scope-contract
    'emmu-kv/spectral-basis-feature
    'spectral-basis
    'emmu-kv-spectral-basis
    'emmu-kv-manifold-spectral-deduplication-and-orthogonal-upgrade
    required-export-slot: 'spectral-basis-iface))
