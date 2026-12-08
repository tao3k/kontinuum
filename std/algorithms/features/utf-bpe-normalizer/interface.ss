;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export UtfBpeNormalizerFeature)

(.def UtfBpeNormalizerFeature
  identity: 'utf-bpe-normalizer
  scope-contract: UtfBpeNormalizerFeatureScopeType
  exports: (.o utf-bpe-normalizer: utf-bpe-normalizer-feature))
