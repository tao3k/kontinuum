;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(bitplane-dma +vocab-centroid-epilogue)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" VocabCentroidEpilogueFeatureContract)
        (only-in "./objects.ss" EnableVocabCentroidEpilogueFeature))

(export Feature)

(.def Feature
  requires: '(bitplane-dma/super32-scatter-gather)
  implied-modules: '()
  refine: EnableVocabCentroidEpilogueFeature
  contract: VocabCentroidEpilogueFeatureContract)
