;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(bitplane-dma +vocab-centroid-epilogue)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        (prefix-in "./centroid-epilogue.ss" impl.))

(export VocabCentroidEpilogueFeatureExports
        EnableVocabCentroidEpilogueFeature)

(def VocabCentroidEpilogueFeatureExports
  (.o (feature := 'vocab-centroid-epilogue-feature)
      (implementation := 'outward-cauchy-schwarz-256b-vocab-epilogue)
      (library := 'tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/interface)
      (vocab-centroid-epilogue-iface := (impl.make-vocab-centroid-epilogue-iface))
      (VocabCentroidEpilogueProto. := impl.VocabCentroidEpilogueProto.)
      (pack-vocab-centroid-epilogue-descriptor! := impl.pack-vocab-centroid-epilogue-descriptor!)
      (verify-vocab-centroid-epilogue-pack := impl.verify-vocab-centroid-epilogue-pack)
      (recertify-vocab-centroid-epilogue-policy! := impl.recertify-vocab-centroid-epilogue-policy!)))

(def (EnableVocabCentroidEpilogueFeature (inherited :~ object?))
  (.o (:: self inherited)
      (vocab-centroid-epilogue := VocabCentroidEpilogueFeatureExports)))
