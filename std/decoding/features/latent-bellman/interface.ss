;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" StdDecodingLatentBellmanFeatureScopeType)
        (only-in "./objects.ss" EnableStdDecodingLatentBellman))

(export Feature)

(.def Feature
  requires: '(decoding/bpat-governor)
  implied-modules: '()
  refine: EnableStdDecodingLatentBellman
  contract: StdDecodingLatentBellmanFeatureScopeType)
