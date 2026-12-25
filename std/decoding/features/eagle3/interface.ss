;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" StdDecodingEagle3FeatureScopeType)
        (only-in "./objects.ss" EnableStdDecodingEagle3))

(export Feature)

(.def Feature
  requires: '(decoding/bpat-governor)
  implied-modules: '()
  refine: EnableStdDecodingEagle3
  contract: StdDecodingEagle3FeatureScopeType)
