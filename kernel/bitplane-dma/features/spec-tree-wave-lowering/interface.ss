;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(bitplane-dma +spec-tree-wave-lowering)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" SpecTreeWaveLoweringFeatureContract)
        (only-in "./objects.ss" EnableSpecTreeWaveLoweringFeature))

(export Feature)

(.def Feature
  requires: '(bitplane-dma/super32-scatter-gather bitplane-dma/wavefront-epilogue-lowering)
  implied-modules: '()
  refine: EnableSpecTreeWaveLoweringFeature
  contract: SpecTreeWaveLoweringFeatureContract)
