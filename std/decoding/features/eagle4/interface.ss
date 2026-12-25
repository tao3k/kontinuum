;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" StdDecodingEagle4FeatureScopeType)
        (only-in "./objects.ss" EnableStdDecodingEagle4))

(export Feature)

(.def Feature
  requires: '(decoding/eagle3)
  implied-modules: '()
  refine: EnableStdDecodingEagle4
  contract: StdDecodingEagle4FeatureScopeType)
