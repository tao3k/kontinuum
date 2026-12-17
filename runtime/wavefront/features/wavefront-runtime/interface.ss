;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(decode +wavefront-runtime)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" DecodeWavefrontRuntimeFeatureContract)
        (only-in "./objects.ss" EnableDecodeWavefrontRuntime))

(export Feature)

(.def Feature
  requires: '(wavefront/expert-planner)
  implied-modules: '()
  refine: EnableDecodeWavefrontRuntime
  contract: DecodeWavefrontRuntimeFeatureContract)
