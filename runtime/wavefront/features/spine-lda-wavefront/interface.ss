;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(decode +spine-lda-wavefront)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" DecodeSpineLdaWavefrontFeatureContract)
        (only-in "./objects.ss" EnableDecodeSpineLdaWavefront))

(export Feature)

(.def Feature
  requires: '(wavefront/expert-planner wavefront/wavefront-runtime)
  implied-modules: '()
  refine: EnableDecodeSpineLdaWavefront
  contract: DecodeSpineLdaWavefrontFeatureContract)
