;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../utf-bpe-normalizer.ss")

(export utf-bpe-normalizer-feature EnableUtfBpeNormalizer)

(.def utf-bpe-normalizer-feature
  feature: 'utf-bpe-normalizer
  implementation: 'byte-phase-automaton-and-flat-bpe-atlas
  (UtfBpeNormalizer. := UtfBpeNormalizer.)
  (build-flat-vocab-atlas := build-flat-vocab-atlas)
  (make-flat-vocab-atlas-from-arrays := make-flat-vocab-atlas-from-arrays)
  (flat-vocab-lookup-slice := flat-vocab-lookup-slice)
  (flat-vocab-maximal-munch-into! := flat-vocab-maximal-munch-into!)
  (utf8-phase-step := utf8-phase-step)
  (mask-draft-probs-utf8! := mask-draft-probs-utf8!))

(def (EnableUtfBpeNormalizer (inherited :~ object?))
  (.o (:: self inherited)
      (utf-bpe-normalizer := utf-bpe-normalizer-feature)))
