;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu-kv +spectral-basis)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuKvSpectralBasisFeatureContract)
        (only-in "./objects.ss" EnableEmmuKvSpectralBasis))

(export Feature)

(.def Feature
  requires: '(emmu-kv/gguf-tensor-index)
  implied-modules: '()
  refine: EnableEmmuKvSpectralBasis
  contract: EmmuKvSpectralBasisFeatureContract)
