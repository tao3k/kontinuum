;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +spectral-basis)`.

(import (only-in :clan/poo/object .o object?)
        "./basis.ss")

(export EmmuKvSpectralBasisExports
        EnableEmmuKvSpectralBasis)

(def EmmuKvSpectralBasisExports
  (.o (feature := 'emmu-kv-spectral-basis)
      (implementation := 'emmu-kv-manifold-spectral-deduplication-and-orthogonal-upgrade)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/interface)
      (spectral-basis-iface := (make-spectral-basis-iface))
      (SpectralBank. := SpectralBank.)
      (build-from-index! := build-spectral-bank-from-index!)
      (build! := build-spectral-bank!)
      (build-from-context! := build-spectral-bank-from-context!)
      (build-basis-only! := build-spectral-basis-only!)
      (close! := close-spectral-bank!)
      (manifold-forward! := spectral-manifold-forward!)
      (orthogonal-upgrade! := spectral-orthogonal-upgrade!)
      (contract-admitted? := spectral-8d-contract-admitted?)))

(def (EnableEmmuKvSpectralBasis (inherited :~ object?))
  (.o (:: self inherited)
      (spectral-basis := EmmuKvSpectralBasisExports)))
